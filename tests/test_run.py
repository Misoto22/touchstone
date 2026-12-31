"""Whole runs: real Git, real test commands, a stand-in for the model and GitHub."""

from __future__ import annotations

import dataclasses

import pytest
from conftest import CODE, FINDING, FIXED, TEST, git, good_fix, write

from touchstone import runner
from touchstone.config import ConfigError
from touchstone.records import Finding

BRANCH = f"touchstone/{Finding.model_validate(FINDING).id}"


def steps(tools, run):
    with tools.journal._open() as connection:
        rows = connection.execute(
            "SELECT name, result FROM steps WHERE run = ? ORDER BY rowid", (run,)
        )
        return rows.fetchall()


def with_project(tools, **changes):
    project = tools.config.project.model_copy(update=changes)
    return dataclasses.replace(tools, config=tools.config.model_copy(update={"project": project}))


def test_a_proven_low_risk_fix_is_offered_as_ready(tools, model, remote, repository):
    state = runner.start(tools, "audit")

    assert (state["outcome"], state["detail"]) == ("proposed", "ready to merge")
    assert [name for name, _ in steps(tools, state["run"])] == [
        "observe", "propose", "reproduce", "verify", "review", "publish",
    ]  # fmt: skip
    pull = tools.forge.pulls[0]
    assert not pull["draft"]
    assert "Proof: **proven**" in pull["body"]
    assert git(remote, "show", f"{BRANCH}:code_under_test.py") + "\n" == FIXED
    changed = git(remote, "diff", "--name-only", "main", BRANCH).split()
    assert changed == ["code_under_test.py", "tests/test_last.py"]
    assert model.seen == [FIXED]
    # The operator's checkout is never touched.
    assert git(repository, "status", "--porcelain") == ""
    assert git(repository, "branch", "--list").split() == ["*", "main"]


def test_a_test_that_passes_without_the_fix_refutes_the_finding(tools, model):
    vacuous = TEST.replace("last([1, 2]), 2", "1, 1")
    model.edit = lambda tree: write(
        tree, {"code_under_test.py": FIXED, "tests/test_last.py": vacuous}, FINDING
    )
    state = runner.start(tools, "audit")

    assert (state["outcome"], state["detail"]) == ("refuted", "the test passes without the fix")
    assert len(model.prompts) == 1, "no review is paid for"
    assert tools.forge.pulls == []


def test_a_fix_that_does_not_fix_is_refuted(tools, model):
    model.edit = lambda tree: write(
        tree, {"code_under_test.py": CODE + "# tried\n", "tests/test_last.py": TEST}, FINDING
    )
    assert runner.start(tools, "audit")["detail"].startswith("the test fails with the fix")


def test_a_test_that_cannot_run_without_the_fix_is_not_proof(tools, model):
    tools = with_project(tools, test_failed=(3,))
    state = runner.start(tools, "audit")

    assert state["outcome"] == "waiting"
    assert "could not run without the fix" in state["detail"]
    assert tools.forge.pulls[0]["draft"]


def test_a_test_file_that_already_failed_proves_nothing(tools, model, repository):
    write(repository, {"tests/test_last.py": TEST})
    git(repository, "add", "--all")
    git(repository, "commit", "--quiet", "--message=broken")
    git(repository, "push", "--quiet", "origin", "main")
    model.edit = lambda tree: write(
        tree, {"code_under_test.py": FIXED, "tests/test_last.py": TEST + "\n"}, FINDING
    )
    assert "did not pass before the change" in runner.start(tools, "audit")["detail"]


def test_a_fix_that_breaks_another_test_goes_no_further(tools, model):
    def edit(tree):
        good_fix(tree)
        write(tree, {"tests/test_other.py": "raise RuntimeError\n"})

    model.edit = edit
    state = runner.start(tools, "audit")
    assert state["outcome"] == "failed"
    assert len(model.prompts) == 1


def test_finding_nothing_is_a_normal_result(tools, model):
    model.edit = lambda tree: write(tree, {}, {"status": "none", "summary": "Read it all."})
    state = runner.start(tools, "audit")
    assert (state["outcome"], state["detail"]) == ("clean", "Read it all.")


@pytest.mark.parametrize(
    ("edit", "detail"),
    [
        (lambda tree: None, "no readable answer"),
        (lambda tree: write(tree, {}, {"status": "proposed"}), "not valid"),
        (lambda tree: write(tree, {}, FINDING), "no file changed"),
    ],
)
def test_an_answer_that_cannot_be_used_is_inconclusive(tools, model, edit, detail):
    model.edit = edit
    state = runner.start(tools, "audit")
    assert state["outcome"] == "inconclusive"
    assert detail in state["detail"]


def test_a_rejected_change_waits_for_a_person_who_can_approve_it(tools, model):
    model.verdict = {"verdict": "reject", "reason": "Changes a default."}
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
    model.verdict = {"verdict": "reject", "reason": "Unsure."}
    state = runner.start(tools, "audit")
    tools.forge.pulls[0]["head"]["sha"] = "0" * 40

    assert runner.answer(tools, state["run"], "approve")["outcome"] == "stale"
    assert tools.forge.pulls[0]["draft"]


def test_the_reason_for_closing_is_told_to_the_next_author(tools, model):
    model.verdict = {"verdict": "reject", "reason": "Unsure."}
    state = runner.start(tools, "audit")
    runner.answer(tools, state["run"], "close", "that is intended")
    assert tools.forge.pulls[0]["state"] == "closed"

    runner.start(tools, "audit")
    author = model.prompts[2]
    assert "last() reads past the end (closed: that is intended)" in author


def test_a_finding_that_already_has_a_pull_request_is_a_duplicate(tools, model):
    runner.start(tools, "audit")
    # Reworded, so it has the same finding but another commit.
    model.edit = lambda tree: write(
        tree,
        {"code_under_test.py": FIXED + "\n", "tests/test_last.py": TEST},
        FINDING,
    )
    assert runner.start(tools, "audit")["outcome"] == "duplicate"
    assert len(tools.forge.pulls) == 1


def test_a_dry_run_publishes_nothing_and_blocks_nothing(tools, remote):
    state = runner.start(tools, "audit", rehearsal=True)
    assert state["outcome"] == "rehearsed"
    assert git(remote, "branch", "--list").split() == ["*", "main"]
    assert tools.journal.known() == ()


def test_a_run_cut_short_continues_without_paying_the_models_again(tools, model):
    tools.forge.fail_open = True
    state = runner.start(tools, "audit")
    assert (state["outcome"], state["detail"]) == ("error", "gh api failed: offline")

    tools.forge.fail_open = False
    resumed = runner.resume(tools, state["run"])
    assert resumed["outcome"] == "proposed"
    assert len(model.prompts) == 2
    assert len(tools.forge.pulls) == 1
    with pytest.raises(ConfigError, match="is over"):
        runner.resume(tools, state["run"])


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
    state = runner.start(tools, "audit")
    assert state["outcome"] == "error"
    assert git(remote, "rev-parse", BRANCH) == before


def test_a_second_run_at_the_same_time_is_refused(tools):
    with runner._exclusive(runner.state_directory(tools.config)), pytest.raises(runner.Busy):
        runner.start(tools, "audit")


def test_cost_is_added_up_and_unknown_when_any_part_is(tools):
    runner.start(tools, "audit")
    row = tools.journal.runs()[0]
    assert (row["cost"], row["tokens_in"], row["tokens_out"]) == (0.75, 18, 7)


def test_an_unknown_loop_starts_nothing(tools):
    with pytest.raises(ConfigError, match="no loop 'nope'"):
        runner.start(tools, "nope")
    assert tools.journal.runs() == []
