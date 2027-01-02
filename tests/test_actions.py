import base64
import json
import os
import threading
from pathlib import Path

import pytest

from touchstone.actions import Actions, Answer, ask
from touchstone.forge import ForgeError
from touchstone.icons import PNG


def run(number, workflow=1, status="completed", conclusion="success", minutes=2, **changes):
    return {
        "id": number,
        "workflow_id": workflow,
        "name": f"W{workflow}",
        "display_title": "a change",
        "head_branch": "main",
        "event": "push",
        "html_url": f"https://github.com/a/b/actions/runs/{number}",
        "status": status,
        "conclusion": conclusion if status == "completed" else None,
        "run_started_at": "2027-01-01T00:00:00Z",
        "updated_at": f"2027-01-01T00:{minutes:02}:00Z",
    } | changes


def step(name, status):
    return {"name": name, "status": status}


class GitHub:
    """Answers like `gh api --include`, and counts."""

    def __init__(self, **answers):
        self.answers = answers
        self.asked = []
        self.left = 4000

    def __call__(self, path, tag):
        if path == "repos/a/b":
            return Answer(200, "", self.left, '{"default_branch": "main"}')
        self.asked.append((path, tag))
        key = next(name for name in ("jobs", "search", "runs", "trees", "blobs") if name in path)
        value = self.answers[key]
        if isinstance(value, Exception):
            raise value
        body = json.dumps(value)
        now = str(hash(body))
        if tag == now:
            return Answer(304, tag, self.left, "")
        return Answer(200, now, self.left, body)


class Clock:
    now = 1000.0

    def __call__(self):
        return self.now


def settle(actions):
    for kept in actions._kept.values():
        if kept.asking:
            kept.asking.result(5)


def read(actions, name="a/b"):
    actions.read((name,))
    settle(actions)
    return actions.read((name,))[name]


def test_a_workflow_that_runs_shows_its_steps_and_the_usual_time():
    jobs = {
        "jobs": [
            {"steps": [step("Set up", "completed"), step("Test", "in_progress")]},
            {"steps": [step("Lint", "queued")]},
            {"steps": []},
        ]
    }
    runs = {"workflow_runs": [run(3, status="in_progress"), run(2, minutes=4), run(1, minutes=2)]}
    found = read(Actions(GitHub(runs=runs, jobs=jobs)))
    [only] = found.workflows
    assert (only.state, only.done, only.total, only.now) == ("running", 1, 3, "Test")
    assert only.usual == 180 and only.finished is None


def test_only_the_last_ended_run_of_each_workflow_is_shown():
    runs = {
        "workflow_runs": [
            run(6, workflow=3, path="dynamic/dependabot/dependabot-updates"),
            run(5, workflow=2, conclusion="skipped"),
            run(4, workflow=1, conclusion="cancelled"),
            run(3, workflow=2),
            run(2, workflow=1),
        ]
    }
    found = read(Actions(GitHub(runs=runs)))
    assert [(each.id, each.state) for each in found.workflows] == [(3, "passed"), (2, "passed")]


def test_a_pull_request_does_not_hide_how_the_project_stands():
    runs = {
        "workflow_runs": [
            run(9, workflow=3, conclusion="failure", event="pull_request"),
            run(8, workflow=2, pull_requests=[{"number": 1}]),
            run(7, workflow=1, status="in_progress", event="pull_request"),
            run(6, workflow=2, conclusion="cancelled"),
            run(5, workflow=1, conclusion="cancelled"),
        ]
    }
    found = read(Actions(GitHub(runs=runs, jobs={"jobs": []})))
    shown = {each.id: each.proposed for each in found.workflows}
    assert shown == {7: True, 6: False, 5: False, 9: True}


@pytest.mark.parametrize(
    ("changes", "is_told"),
    [
        ({"head_branch": "feature/x"}, False),
        ({"head_branch": "feature/x", "event": "workflow_dispatch"}, False),
        ({"head_branch": "v1.2.0"}, True),
        ({"head_branch": None}, True),
    ],
)
def test_only_the_default_branch_and_versions_tell_how_the_project_stands(changes, is_told):
    runs = {"workflow_runs": [run(2, **changes), run(1, conclusion="failure")]}
    found = read(Actions(GitHub(runs=runs, jobs={"jobs": []})))
    assert [each.id for each in found.workflows if not each.proposed] == [2 if is_told else 1]


def test_no_workflow_is_left_out():
    runs = [run(20 - number, workflow=number) for number in range(12)]
    runs.append(run(1, workflow=99, conclusion="failure"))
    found = read(Actions(GitHub(runs={"workflow_runs": runs}, jobs={"jobs": []})))
    assert len(found.workflows) == 13


def test_who_looks_after_a_long_time_sees_the_last_answer_until_there_is_a_newer():
    github, clock = GitHub(runs={"workflow_runs": [run(1)]}), Clock()
    actions = Actions(github, clock=clock)
    before = read(actions)
    github.answers["runs"] = {"workflow_runs": [run(2)]}
    clock.now += 6 * 3600
    assert actions.read(("a/b",))["a/b"].workflows[0].id == 1
    settle(actions)
    found = actions.read(("a/b",))["a/b"]
    assert found.workflows[0].id == 2 and found.at >= before.at


def test_after_a_restart_it_says_what_it_knew_and_asks_again():
    github = GitHub(runs={"workflow_runs": [run(1)]}, search={"items": []})
    before = Actions(github)
    before.of("a")
    read(before)
    after = Actions(github)
    after.restore(json.loads(json.dumps(before.remember())))
    github.asked.clear()
    assert after.read(("a/b",))["a/b"].workflows[0].id == 1
    settle(after)
    assert len(github.asked) == 1


def test_the_latest_runs_of_all_workflows_are_kept_without_another_request():
    runs = [run(50, status="in_progress")] + [
        run(number, minutes=number % 7, conclusion="failure" if number == 29 else "success")
        for number in range(30, 0, -1)
    ]
    github = GitHub(runs={"workflow_runs": runs}, jobs={"jobs": []})
    found = read(Actions(github))
    assert [each.id for each in found.past] == list(range(30, 6, -1))
    assert [(each.state, each.seconds) for each in found.past[:2]] == [
        ("passed", 120),
        ("failed", 60),
    ]
    assert len(github.asked) == 2, "the runs, and the steps of the one that goes on"


@pytest.mark.parametrize(
    ("steps", "state"), [([], "unstarted"), ([step("Test", "completed")], "failed")]
)
def test_a_job_without_a_machine_did_not_fail(steps, state):
    runs = {"workflow_runs": [run(1, conclusion="failure")]}
    found = read(Actions(GitHub(runs=runs, jobs={"jobs": [{"steps": steps}]})))
    assert found.workflows[0].state == state


def test_it_asks_again_only_after_a_while_and_with_the_tag():
    github, clock = GitHub(runs={"workflow_runs": [run(1)]}), Clock()
    actions = Actions(github, clock=clock)
    read(actions)
    read(actions)
    assert len(github.asked) == 1
    clock.now += 31
    found = read(actions)
    assert len(github.asked) == 2 and github.asked[1][1], "a tag makes the answer free"
    assert found.workflows[0].state == "passed"


def test_it_keeps_the_last_answer_when_github_fails_and_waits_before_it_tries_again():
    github, clock = GitHub(runs={"workflow_runs": [run(1)]}), Clock()
    actions = Actions(github, clock=clock)
    read(actions)
    github.answers["runs"] = ForgeError("gh api failed: no network")
    clock.now += 31
    found = read(actions)
    assert found.problem and found.workflows[0].id == 1
    clock.now += 31
    read(actions)
    assert len(github.asked) == 2


def test_it_leaves_requests_for_the_owner():
    github, clock = GitHub(runs={"workflow_runs": [run(1)]}), Clock()
    github.left = 100
    actions = Actions(github, clock=clock)
    read(actions)
    clock.now += 31
    read(actions)
    assert len(github.asked) == 1


def test_an_answer_of_another_shape_is_a_problem_and_no_crash():
    found = read(Actions(GitHub(runs={"message": "moved"})))
    assert found.workflows is None and "could not be read" in found.problem


def test_many_who_look_at_once_ask_once():
    github = GitHub(runs={"workflow_runs": [run(1)]})
    actions = Actions(github)
    everybody = [threading.Thread(target=read, args=(actions,)) for _ in range(8)]
    for each in everybody:
        each.start()
    for each in everybody:
        each.join()
    assert len(github.asked) == 1


def test_the_repositories_of_an_account_are_those_with_recent_work():
    items = [
        {"full_name": "a/new", "pushed_at": "2999-01-01T00:00:00Z"},
        {"full_name": "a/old", "pushed_at": "2001-01-01T00:00:00Z"},
    ]
    assert Actions(GitHub(search={"items": items})).of("a") == ("a/new",)


@pytest.mark.parametrize(("picture", "found"), [(PNG + b"icon", PNG + b"icon"), (b"<html>", b"")])
def test_an_icon_is_looked_for_once_a_day(picture, found):
    tree = [
        {"type": "tree", "path": "public"},
        {"type": "blob", "path": "public/icon-192.png", "size": 9, "sha": "abc"},
    ]
    content = base64.encodebytes(picture).decode()
    github = GitHub(trees={"tree": tree}, blobs={"content": content})
    actions = Actions(ask=github)
    assert actions.icon("a/b") == actions.icon("a/b") == found
    assert [path for path, _ in github.asked] == [
        "repos/a/b/git/trees/HEAD?recursive=1",
        "repos/a/b/git/blobs/abc",
    ]


def test_without_an_icon_there_is_nothing_and_without_an_answer_not_even_that():
    assert Actions(ask=GitHub(trees={"tree": []})).icon("a/b") == b""
    assert Actions(ask=GitHub(trees=ForgeError("away"))).icon("a/b") is None


def test_what_it_needs_is_read_again_only_after_a_commit(monkeypatch):
    monkeypatch.setattr("touchstone.development._guarded", lambda found: True)
    asked, commit = [], ["c1"]
    page = '{"name": "@a/kit", "dependencies": {"@a/core": "1.0.0"}}'

    def query(text, variables):
        asked.append(variables)
        if "f0" in variables:
            return {"repository": {"f0": {"text": page}}}
        if "after" in variables:
            pytest.fail("there is no further page")
        nothing = {"nodes": [], "totalCount": 0}
        lists = ("open", "over", "openIssues", "closedIssues", "milestones", "releases")
        return {
            "repository": dict.fromkeys(lists, nothing)
            | dict.fromkeys(("description", "homepageUrl", "primaryLanguage", "latestRelease"))
            | {"isPrivate": False, "vulnerabilityAlerts": None}
            | {"defaultBranchRef": {"target": {"oid": commit[0]}}}
        }

    github = GitHub(trees={"tree": [{"type": "blob", "path": "package.json"}]})
    clock = Clock()
    actions = Actions(github, query, clock)

    def relations():
        actions.development(("a/b",))
        settle(actions)
        return actions.development(("a/b",))["a/b"].value.relations

    found = relations()
    assert found.publishes == ("@a/kit",) and found.links[0].name == "@a/core"
    for expected in (3, 5):
        clock.now += 1000
        assert relations() == found
        assert len(asked) == expected
        commit[0] = "c2"


def test_the_answer_of_gh_is_taken_apart(tmp_path: Path, monkeypatch):
    program = tmp_path / "gh"
    program.write_text(
        '#!/bin/sh\nprintf \'HTTP/2.0 304 Not Modified\\r\\nEtag: W/"x"\\r\\n'
        "X-Ratelimit-Resource: core\\r\\nX-Ratelimit-Remaining: 7\\r\\n\\r\\n'\n"
        "echo 'gh: HTTP 304' >&2\nexit 1\n"
    )
    program.chmod(0o755)
    monkeypatch.setenv("PATH", f"{tmp_path}:{os.environ['PATH']}")
    assert ask("repos/a/b", 'W/"x"') == Answer(304, 'W/"x"', 7, "")
    program.write_text("#!/bin/sh\necho 'not signed in' >&2\nexit 4\n")
    with pytest.raises(ForgeError, match="not signed in"):
        ask("repos/a/b", "")


def test_a_log_with_colours_is_asked_for_in_so_many_words(tmp_path: Path, monkeypatch):
    """`gh` keeps them back otherwise, with an answer that looks fine and is empty."""
    program = tmp_path / "gh"
    program.write_text(
        "#!/bin/sh\nprintf 'HTTP/2.0 200 OK\\r\\n\\r\\n'\n"
        '[ "$2" = --allow-escape-sequences ] && { printf red; exit 0; }\n'
        "echo 'pass --allow-escape-sequences to allow them' >&2\nexit 1\n"
    )
    program.chmod(0o755)
    monkeypatch.setenv("PATH", f"{tmp_path}:{os.environ['PATH']}")
    assert ask("repos/a/b/actions/jobs/1/logs", "").body == "red"
