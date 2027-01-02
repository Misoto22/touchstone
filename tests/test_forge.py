"""What is learned from GitHub's answers. `gh` itself is replaced."""

import json

import pytest
from conftest import FINDING

from touchstone.conversation import Check, mark_origin
from touchstone.forge import ForgeError, GitHub
from touchstone.journal import Known
from touchstone.records import Finding


def pull(number, *, branch="touchstone/abc", home="Someone/Project", **more):
    head = {"ref": branch, "repo": {"full_name": home} if home else None}
    usual = {"state": "open", "draft": True, "merged_at": None, "title": "fix: x", "body": None}
    return {"number": number, "head": head, **usual, **more}


def known(state):
    return Known("abc", "Kept title", "Kept", state, "reason", ("a.py",), 1)


def learn(monkeypatch, pulls, recorded=()):
    github = GitHub("someone/project", "main")
    answers = {"files": [{"filename": "src/a.py"}]}
    monkeypatch.setattr(
        github, "_api", lambda path, **_: answers["files"] if "/files" in path else pulls
    )
    return github.findings(tuple(recorded))


def test_a_fresh_machine_learns_titles_files_and_states(monkeypatch):
    finding = Finding.model_validate(FINDING)
    [found] = learn(
        monkeypatch, [pull(4, body=f"text\n{mark_origin('audit', finding)}", merged_at="2026")]
    )
    assert (found.title, found.state, found.loop) == (finding.title, "merged", "audit")
    assert (found.paths, found.pull) == (("src/a.py",), 4)


def test_pull_requests_from_elsewhere_teach_nothing(monkeypatch):
    others = [pull(1, home="stranger/project"), pull(2, home=None), pull(3, branch="feat/x")]
    assert learn(monkeypatch, others) == ()


def test_the_journal_keeps_its_own_words_until_github_disagrees(monkeypatch):
    assert learn(monkeypatch, [pull(1)], [known("waiting")]) == ()
    assert learn(monkeypatch, [pull(1, state="closed")], [known("closed")]) == ()
    [closed] = learn(monkeypatch, [pull(1, state="closed")], [known("waiting")])
    assert (closed.state, closed.title) == ("closed", "Kept title")
    [merged] = learn(monkeypatch, [pull(1, state="closed", merged_at="x")], [known("closed")])
    assert merged.state == "merged"


def check(name, conclusion, run=5, status="COMPLETED"):
    kind = {"__typename": "CheckRun", "databaseId": run}
    return kind | {"name": name, "status": status, "conclusion": conclusion}


def rollup(*checks):
    return {"statusCheckRollup": {"contexts": {"nodes": list(checks)}}}


def said(name, body, when, author="someone", kind="User", **more):
    who = {"__typename": kind, "login": author} if author else None
    return {
        "id": name,
        "body": body,
        "createdAt": when,
        "viewerDidAuthor": False,
        "author": who,
    } | more


def talk(monkeypatch, main=None, **changes):
    """One answer of GitHub's, cut down to what is asked for."""
    commit = {"author": {"email": "a@b"}, "parents": {"nodes": [{"oid": "b" * 40}]}}
    pull = {
        "url": "u", "state": "OPEN", "isDraft": False, "isCrossRepository": False,
        "headRefName": "touchstone/abc", "headRefOid": "a" * 40, "body": "",
        "commits": {"nodes": [{"commit": commit}]},
        "tip": {"nodes": [{"commit": {"statusCheckRollup": None}}]},
        "comments": {"nodes": []}, "reviews": {"nodes": []}, "reviewThreads": {"nodes": []},
    } | changes  # fmt: skip
    answer = {"data": {"repository": {"object": main, "pullRequest": pull}}}
    github = GitHub("someone/project", "main")
    monkeypatch.setattr(github, "_gh", lambda *_, **__: json.dumps(answer))
    return github.conversation(1)


def test_checks_that_fail_on_the_default_branch_too_say_nothing(monkeypatch):
    status = {"__typename": "StatusContext", "context": "deploy", "state": "ERROR"}
    tip = rollup(check("lint", "FAILURE"), check("old", "FAILURE"), check("x", "CANCELLED"), status)
    found = talk(monkeypatch, rollup(check("old", "FAILURE")), tip={"nodes": [{"commit": tip}]})
    assert [(c.name, c.run) for c in found.failing] == [("lint", 5), ("deploy", None)]
    assert not found.running
    going = rollup(check("lint", None, status="IN_PROGRESS"))
    assert talk(monkeypatch, tip={"nodes": [{"commit": going}]}).running


def test_what_fails_on_a_commit_is_named(monkeypatch):
    github = GitHub("someone/project", "main")
    tip = rollup(check("lint", "FAILURE"), check("fine", "SUCCESS"), check("x", "CANCELLED"))
    answers = [{"data": {"repository": {"object": tip}}}, {"data": {"repository": None}}]
    monkeypatch.setattr(github, "_gh", lambda *_, **__: json.dumps(answers.pop(0)))
    assert [(each.name, each.run) for each in github.broken("abc")] == [("lint", 5)]
    with pytest.raises(ForgeError):
        github.broken("abc")


def test_everything_people_say_is_read_in_order(monkeypatch):
    threads = [
        {"isResolved": done, "path": "a.py", "line": 3, "comments": {"nodes": [said(n, "x", "2")]}}
        for n, done in (("open", False), ("done", True))
    ]
    reviews = [
        said("approval", "nice", "4", state="APPROVED"),
        said("review", "no", "3", state="CHANGES_REQUESTED"),
    ]
    found = talk(
        monkeypatch,
        comments={"nodes": [said("app", "hi", "1", kind="Bot"), said("gone", "hm", "5", None)]},
        reviews={"nodes": reviews},
        reviewThreads={"nodes": threads},
    )
    assert [c.id for c in found.comments] == ["app", "open", "review", "gone"]
    assert [c.person for c in found.comments] == [False, True, True, False]
    assert found.comments[1].where == "a.py:3"


def test_an_answer_that_makes_no_sense_is_an_error(monkeypatch):
    with pytest.raises(ForgeError, match="could not be read"):
        talk(monkeypatch, commits={"nodes": []})


def logs(monkeypatch, answers):
    """Answers by the end of the address. What is missing is refused."""
    github = GitHub("someone/project", "main")

    def gh(*arguments, **_):
        for end, answer in answers.items():
            if arguments[1].endswith(end):
                return answer if isinstance(answer, str) else json.dumps(answer)
        raise ForgeError("gh api failed: HTTP 404")

    monkeypatch.setattr(github, "_gh", gh)
    return github


def test_a_log_is_cut_to_what_led_to_the_last_error(monkeypatch):
    time = "2027-01-01T00:00:00.0000000Z "
    lines = ["start", "\x1b[31mE501 too long\x1b[0m", "##[error]exit code 1", "Cleaning up"]
    log = "\n".join(time + line for line in lines)
    github = logs(monkeypatch, {"jobs/5": {"steps": [{}]}, "/logs": log})
    assert github.log(Check("lint", 5)) == "start\nE501 too long\n##[error]exit code 1"
    assert "no log" in github.log(Check("deploy"))


def test_a_job_that_never_started_says_nothing_about_the_code(monkeypatch):
    assert logs(monkeypatch, {"jobs/5": {"steps": []}}).log(Check("lint", 5)) is None


def test_a_check_without_a_log_is_known_by_its_notes(monkeypatch):
    answers = {"check-runs/5": {"output": {"title": "2 problems"}}}
    answers["annotations"] = [{"message": "unused import"}]
    assert logs(monkeypatch, answers).log(Check("app", 5)) == "2 problems\nunused import"


def test_a_workflow_between_two_jobs_still_runs(monkeypatch):
    def tip(*suites):
        commit = rollup(check("first", "SUCCESS")) | {"checkSuites": {"nodes": list(suites)}}
        return {"nodes": [{"commit": commit}]}

    over = {"status": "COMPLETED", "workflowRun": {"databaseId": 1}}
    going = {"status": "IN_PROGRESS", "workflowRun": {"databaseId": 2}}
    idle = {"status": "QUEUED", "workflowRun": None}
    found = talk(monkeypatch, tip=tip(over, idle))
    assert found.passed and not found.running
    assert talk(monkeypatch, tip=tip(over, going)).running
    assert not talk(monkeypatch).passed
