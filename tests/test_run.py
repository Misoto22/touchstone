"""Whole runs: real Git, real tests, the real tools, a stand-in for the model and GitHub."""

import dataclasses

import pytest
from conftest import CODE, FINDING, FIXED, GOOD, TEST, fix, git, submit, verdict, write

from touchstone import runner
from touchstone.config import ConfigError, Limits, Model, Models
from touchstone.engines import Session
from touchstone.journal import Known
from touchstone.machine import state_directory
from touchstone.records import Finding, Suspect

BRANCH = f"touchstone/{Finding.model_validate(FINDING).id}"
VACUOUS = TEST.replace("last([1, 2]), 2", "1, 1")
SUSPECTS = [
    Suspect(title=f"{name} looks wrong", paths=(name,), reason="It reads too far.")
    for name in ("run_tests.py", "code_under_test.py")
]


def nothing(box):
    box.call("report_nothing", summary="Read it all.")


def configured(tools, **changes):
    return dataclasses.replace(tools, config=tools.config.model_copy(update=changes))


def with_project(tools, **changes):
    return configured(tools, project=tools.config.project.model_copy(update=changes))


@pytest.fixture
def once(tools):
    """Without second attempts, so that the first result decides."""
    return configured(tools, limits=Limits(attempts=1))


@pytest.fixture
def scouted(tools):
    return configured(tools, model=Models(scout=Model()))


def steps(tools, run):
    return [(row["name"], row["result"]) for row in tools.journal.steps(run)[run]]


def test_a_proven_low_risk_fix_is_offered_as_ready(tools, model, remote, repository):
    state = runner.start(tools, "audit")

    assert (state["outcome"], state["detail"]) == ("proposed", "ready to merge")
    assert [name for name, _ in steps(tools, state["run"])] == [
        "observe", "scout", "repair", "reproduce", "verify", "review", "publish",
    ]  # fmt: skip
    pull = tools.forge.pulls[0]
    assert not pull["draft"]
    assert "Proof: **proven**" in pull["body"]
    assert git(remote, "show", f"{BRANCH}:code_under_test.py") + "\n" == FIXED
    changed = git(remote, "diff", "--name-only", "main", BRANCH).split()
    assert changed == ["code_under_test.py", "tests/test_last.py"]
    assert model.seen == [CODE, FIXED]
    # The operator's checkout is never touched.
    assert git(repository, "status", "--porcelain") == ""
    assert git(repository, "branch", "--list").split() == ["*", "main"]


def test_an_unproven_fix_goes_back_with_the_evidence_and_keeps_its_work(tools, model):
    model.author = [fix(GOOD | {"tests/test_last.py": VACUOUS}), fix()]
    state = runner.start(tools, "audit")

    assert state["outcome"] == "proposed"
    assert model.roles() == ["author", "author", "reviewer"]
    assert "the test passes without the fix" in model.tasks[1][1]
    assert model.seen[1] == FIXED, "the second attempt starts from the first"


def test_a_rejection_that_can_be_mended_goes_back_to_the_author(tools, model):
    model.reviewer = [verdict("reject", "An unrelated edit.", fixable=True), verdict("approve")]
    state = runner.start(tools, "audit")
    assert state["outcome"] == "proposed"
    assert model.roles() == ["author", "reviewer", "author", "reviewer"]
    assert "An unrelated edit." in model.tasks[2][1]


def test_attempts_run_out(tools, model):
    model.author = [fix(GOOD | {"tests/test_last.py": VACUOUS})]
    state = runner.start(tools, "audit")
    assert (state["outcome"], state["detail"]) == ("refuted", "the test passes without the fix")
    assert model.roles() == ["author"] * 3, "no review is paid for"
    assert tools.forge.pulls == []


def test_a_fix_that_does_not_fix_is_refuted(once, model):
    model.author = [fix(GOOD | {"code_under_test.py": CODE + "# tried\n"})]
    assert runner.start(once, "audit")["detail"].startswith("the test fails with the fix")


def test_a_test_that_cannot_run_without_the_fix_is_not_proof(tools):
    state = runner.start(with_project(tools, test_failed=(3,)), "audit")
    assert state["outcome"] == "waiting"
    assert "could not run without the fix" in state["detail"]
    assert tools.forge.pulls[0]["draft"]


def test_a_test_file_that_already_failed_proves_nothing(tools, model, repository, monkeypatch):
    # A task is carried out also while the tests fail, and a loop would not come this far.
    monkeypatch.setattr("touchstone.steps.scout.unsound", lambda tools, base: "")
    write(repository, {"tests/test_last.py": TEST})
    git(repository, "add", "--all")
    git(repository, "commit", "--quiet", "--message=broken")
    git(repository, "push", "--quiet", "origin", "main")
    model.author = [fix(GOOD | {"tests/test_last.py": TEST + "\n"})]
    assert "did not pass before the change" in runner.start(tools, "audit")["detail"]


def test_a_fix_that_breaks_another_test_goes_back_with_the_output(tools, model):
    broken = GOOD | {"tests/test_other.py": "raise RuntimeError('told to the author')\n"}
    whole = GOOD | {"tests/test_other.py": "import unittest\n"}
    model.author = [fix(broken), fix(whole)]
    assert runner.start(tools, "audit")["outcome"] == "proposed"
    assert "told to the author" in model.tasks[1][1]


def test_finding_nothing_is_a_normal_result(tools, model):
    model.author = [nothing]
    state = runner.start(tools, "audit")
    assert (state["outcome"], state["detail"]) == ("clean", "Read it all.")


@pytest.mark.parametrize(
    ("script", "outcome"), [(lambda box: None, "stopped"), (submit(tests=()), "inconclusive")]
)
def test_a_session_that_leaves_nothing_usable_is_named(tools, model, script, outcome):
    model.author = [script]
    assert runner.start(tools, "audit")["outcome"] == outcome


def test_suspects_are_examined_in_turn(scouted, model):
    model.scout = [lambda box: box.call("report_suspects", suspects=SUSPECTS)]
    model.author = [nothing, fix()]
    assert runner.start(scouted, "audit")["outcome"] == "proposed"
    assert model.roles() == ["scout", "author", "author", "reviewer"]
    assert "run_tests.py looks wrong" in model.tasks[1][1]
    assert "code_under_test.py looks wrong" in model.tasks[2][1]


def test_no_author_is_paid_when_every_suspect_is_known(scouted, model):
    known = Known("1", "code_under_test.py looks wrong", "", "closed", "no", (SUSPECTS[1].paths), 1)
    scouted.journal.adopt(known)
    model.scout = [lambda box: box.call("report_suspects", suspects=SUSPECTS[1:])]
    assert runner.start(scouted, "audit")["outcome"] == "clean"
    assert model.roles() == ["scout"]


def test_a_rejected_change_waits_for_a_person_who_can_approve_it(tools, model):
    model.reviewer = [verdict("reject", "Changes a default.")]
    state = runner.start(tools, "audit")
    assert state["outcome"] == "waiting"
    assert "Changes a default." in state["detail"]
    assert tools.forge.pulls[0]["draft"]

    decided = runner.answer(tools, state["run"], "approve")
    assert decided["outcome"] == "proposed"
    assert not tools.forge.pulls[0]["draft"]
    with pytest.raises(ConfigError, match="not waiting"):
        runner.answer(tools, state["run"], "approve")


def test_approval_does_not_cover_a_branch_that_moved(tools, model):
    model.reviewer = [verdict("reject", "Unsure.")]
    state = runner.start(tools, "audit")
    tools.forge.pulls[0]["head"]["sha"] = "0" * 40
    assert runner.answer(tools, state["run"], "approve")["outcome"] == "stale"
    assert tools.forge.pulls[0]["draft"]


def test_a_declined_finding_is_remembered_however_it_is_worded(tools, model):
    model.reviewer = [verdict("reject", "Unsure.")]
    state = runner.start(tools, "audit")
    runner.answer(tools, state["run"], "close", "that is intended")
    assert tools.forge.pulls[0]["state"] == "closed"

    recalled = []
    model.author = [
        lambda box: (
            recalled.append(box.call("recall", query="reading the last item")),
            fix(title="last() reads one past the end of its items")(box),
        )
    ]
    state = runner.start(tools, "audit")
    assert "(closed: that is intended)" in model.tasks[2][1]
    assert "that is intended" in recalled[0]
    assert state["outcome"] == "duplicate"
    assert len(tools.forge.pulls) == 1


def test_what_github_knows_is_learned_before_a_run(tools, model):
    tools.forge.news = (
        Known("abc", "last() is off", "", "waiting", "open", ("code_under_test.py",), 7),
    )
    state = runner.start(tools, "audit")
    assert state["outcome"] == "duplicate"
    assert "pull request 7" in state["detail"]


def test_a_changelog_that_every_change_touches_holds_nobody_up(tools, model):
    shared = ("CHANGELOG.md", "README.md", "other.py")
    tools.forge.news = (Known("abc", "Other", "", "waiting", "open", shared, 7),)
    model.author = [fix(GOOD | {"CHANGELOG.md": "- last() works\n"})]
    assert runner.start(tools, "audit")["outcome"] == "proposed"
    asked = model.tasks[0][1]
    assert "- other.py" in asked and "- CHANGELOG.md" not in asked


def test_a_change_to_prose_waits_for_whoever_has_it_open(tools, model):
    tools.forge.news = (Known("abc", "Other", "", "waiting", "open", ("other.py", "README.md"), 7),)
    model.author = [fix({"README.md": "Better.\n"}, tests=[])]
    assert runner.start(tools, "audit")["outcome"] == "duplicate"


def test_no_model_runs_while_enough_pull_requests_wait(tools, model):
    tools = configured(tools, limits=Limits(open_pulls=1))
    tools.forge.news = (Known("abc", "Other", "", "waiting", "open", ("other.py",), 7),)
    assert runner.start(tools, "audit")["outcome"] == "full"
    assert model.tasks == []


def test_a_dry_run_publishes_nothing_and_can_be_published_elsewhere(tools, model, remote, tmp_path):
    state = runner.start(tools, "audit", rehearsal=True)
    assert state["outcome"] == "rehearsed"
    assert git(remote, "branch", "--list").split() == ["*", "main"]
    assert tools.journal.known() == ()

    runner.export(state, tmp_path / "change.json")
    asked = len(model.tasks)
    assert runner.publish_exported(tools, tmp_path / "change.json")["outcome"] == "proposed"
    assert len(model.tasks) == asked
    assert [name for name, _ in steps(tools, tools.journal.runs()[0]["id"])] == ["publish"]
    (tmp_path / "change.json").write_text('{"loop": "audit"}')
    with pytest.raises(ConfigError, match="does not hold a change"):
        runner.publish_exported(tools, tmp_path / "change.json")


def test_a_run_cut_short_continues_without_paying_the_models_again(tools, model):
    tools.forge.fail_open = True
    state = runner.start(tools, "audit")
    assert (state["outcome"], state["detail"]) == ("error", "gh api failed: offline")

    tools.forge.fail_open = False
    resumed = runner.resume(tools, state["run"])
    assert resumed["outcome"] == "proposed"
    assert model.roles() == ["author", "reviewer"]
    assert len(tools.forge.pulls) == 1
    with pytest.raises(ConfigError, match="is over"):
        runner.resume(tools, state["run"])


def test_a_usage_limit_pauses_the_run_where_it_is(tools, model):
    spent = Session(failure="90% of the five_hour window is used", exhausted=True)
    work = model.session
    model.session = lambda *a: spent if a[2].role == "reviewer" else work(*a)
    state = runner.start(tools, "audit")
    assert state["outcome"] == "paused"
    assert steps(tools, state["run"])[-1] == ("review", "paused")
    assert tools.journal.paused() == state["run"]

    model.session = work
    assert runner.resume(tools, state["run"])["outcome"] == "proposed"
    assert model.roles() == ["author", "reviewer"]
    assert tools.journal.paused() is None


def test_a_crash_after_the_pull_request_was_opened_adopts_it(tools, monkeypatch):
    real = tools.journal.settle
    calls = []

    def crash(*arguments):
        calls.append(arguments)
        if len(calls) == 1:
            raise KeyboardInterrupt
        real(*arguments)

    monkeypatch.setattr(tools.journal, "settle", crash)
    with pytest.raises(KeyboardInterrupt):
        runner.start(tools, "audit")
    run = tools.journal.runs()[0]
    assert (run["outcome"], run["detail"]) == ("error", "KeyboardInterrupt")

    assert runner.resume(tools, run["id"])["outcome"] == "proposed"
    assert len(tools.forge.pulls) == 1


def test_a_branch_with_other_work_is_never_overwritten(tools, remote, repository):
    git(repository, "push", "--quiet", "origin", f"main:refs/heads/{BRANCH}")
    before = git(remote, "rev-parse", BRANCH)
    assert runner.start(tools, "audit")["outcome"] == "error"
    assert git(remote, "rev-parse", BRANCH) == before


def test_a_second_run_at_the_same_time_is_refused(tools):
    with runner._exclusive(state_directory(tools.config)), pytest.raises(runner.Busy):
        runner.start(tools, "audit")


def test_cost_is_added_up_and_tool_calls_are_kept(tools):
    state = runner.start(tools, "audit")
    row = tools.journal.runs()[0]
    assert (row["cost"], row["tokens_in"], row["tokens_out"]) == (1.0, 20, 10)
    repair = next(
        row for row in tools.journal.steps(state["run"])[state["run"]] if row["name"] == "repair"
    )
    assert [call["tool"] for call in tools.journal.calls(repair["id"])] == ["report_fix"]


def test_an_unknown_loop_starts_nothing(tools):
    with pytest.raises(ConfigError, match="no loop 'nope'"):
        runner.start(tools, "nope")
    assert tools.journal.runs() == []
