"""The loop that takes its work from checks that fail on GitHub."""

import dataclasses

import pytest
from conftest import GOOD, fix, git, verdict, write

from touchstone import runner
from touchstone.config import LOOPS, Loop
from touchstone.conversation import Check
from touchstone.steps import soundness

LINT = Check("lint", 5)


@pytest.fixture
def devops(tools):
    loops = {"devops": Loop.model_validate(LOOPS["devops"])}
    found = dataclasses.replace(tools, config=tools.config.model_copy(update={"loop": loops}))
    found.forge.failing = (LINT,)
    return found


def nothing(box):
    box.call("report_nothing", summary="a credential has expired")


def test_the_author_gets_what_failed_and_no_model_searches(devops, model):
    model.author, model.reviewer = [fix()], [verdict("approve")]
    state = runner.start(devops, "devops")
    assert state["outcome"] == "proposed"
    assert model.roles() == ["author", "reviewer"]
    assert "the log of lint" in model.tasks[0][1] and "suspects the defect" not in model.tasks[0][1]


def test_a_change_to_a_workflow_waits_for_a_person(devops, model):
    model.author = [fix(GOOD | {".github/workflows/ci.yml": "on: push\n"})]
    model.reviewer = [verdict("approve")]
    state = runner.start(devops, "devops")
    assert state["outcome"] == "waiting" and devops.forge.pulls[0]["draft"]


def test_one_pull_request_at_a_time(devops, model):
    model.author, model.reviewer = [fix()], [verdict("approve")]
    runner.start(devops, "devops")
    again = runner.start(devops, "devops")
    assert again["outcome"] == "duplicate" and len(devops.forge.pulls) == 1


def test_the_same_failure_is_looked_into_once(devops, model, monkeypatch):
    model.author = [nothing]
    assert runner.start(devops, "devops")["detail"] == "a credential has expired"
    assert runner.start(devops, "devops")["outcome"] == "clean"
    assert model.roles() == ["author"]
    monkeypatch.setattr(devops.forge, "log", lambda check: "something else\n##[error]exit code 1")
    runner.start(devops, "devops")
    assert model.roles() == ["author", "author"]


def test_a_failure_nobody_came_to_a_result_about_is_taken_up_again(devops, model):
    model.author = [lambda box: None, nothing]
    assert runner.start(devops, "devops")["outcome"] == "stopped"
    runner.start(devops, "devops")
    assert model.roles() == ["author", "author"]


@pytest.mark.parametrize("failing", [(), (Check("never ran", 6),)])
def test_without_a_failure_no_model_is_asked(devops, model, failing):
    devops.forge.failing = failing
    assert runner.start(devops, "devops")["outcome"] == "clean"
    assert model.roles() == []


def test_a_broken_setup_is_work_and_no_obstacle(devops, model):
    project = devops.config.project.model_copy(update={"setup": (("false",),)})
    config = devops.config.model_copy(update={"project": project})
    model.author = [nothing]
    runner.start(dataclasses.replace(devops, config=config), "devops")
    assert "`false` exited with 1" in model.tasks[0][1]


@pytest.fixture
def rotten(repository):
    """A test on the default branch that fails now, and that GitHub last saw passing."""
    write(repository, {"tests/test_rot.py": "raise SystemExit(1)\n"})
    git(repository, "add", "--all")
    git(repository, "commit", "--quiet", "--message=rot")
    git(repository, "push", "--quiet", "origin", "main")


def test_what_github_has_not_seen_failing_is_work_too(devops, model, rotten):
    devops.forge.failing = ()
    model.author = [nothing]
    runner.start(devops, "devops")
    assert "exited with 1" in model.tasks[0][1]


def test_nobody_looks_for_defects_while_the_tests_fail(tools, model, rotten):
    state = runner.start(tools, "audit")
    assert state["outcome"] == "broken" and "exited with 1" in state["detail"]
    assert model.roles() == []


def test_tests_that_passed_are_not_run_again_the_same_day(tools, model, monkeypatch):
    base = tools.workspace.fetch()
    assert soundness.unsound(tools, base) == ""
    monkeypatch.setattr(soundness, "project", None)
    assert soundness.unsound(tools, base) == ""
