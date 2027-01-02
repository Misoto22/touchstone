"""Tasks that a person sets, and what comes of them."""

import pytest
from conftest import fix, verdict

from touchstone import progress, runner, watching
from touchstone.config import ConfigError


def test_a_task_goes_the_same_way_as_a_fix(tools, model):
    runner.set_task(tools, "Make `half` round down.")
    model.author, model.reviewer = [fix()], [verdict("approve")]
    state = runner.take(tools)
    assert state["outcome"] == "proposed" and model.roles() == ["author", "reviewer"]
    written, judged = (task for _, task in model.tasks)
    assert "Make `half` round down." in written and "Find the defect yourself" not in written
    assert "Make `half` round down." in judged
    assert runner.take(tools) is None
    [run] = tools.journal.runs()
    assert run["loop"] == "task" and run["title"] == "Make `half` round down."
    assert "scout" not in [step["name"] for step in tools.journal.steps(run["id"])[run["id"]]]


def test_an_attempt_that_fails_keeps_the_task_in_view(tools, model):
    runner.set_task(tools, "Make `half` round down.")
    model.author = [fix(), fix()]
    model.reviewer = [verdict("reject", fixable=True), verdict("approve")]
    runner.take(tools)
    again = [task for role, task in model.tasks if role == "author"][1]
    assert "Make `half` round down." in again and "did not hold up" in again


def test_a_task_is_done_however_much_waits(tools, model):
    limits = tools.config.limits.model_copy(update={"open_pulls": 1})
    object.__setattr__(tools, "config", tools.config.model_copy(update={"limits": limits}))
    model.author, model.reviewer = [fix()], [verdict("approve")]
    runner.start(tools, "audit")
    assert runner.start(tools, "audit")["outcome"] == "full"
    runner.set_task(tools, "Something else.")
    assert runner.take(tools)["outcome"] != "full"


def test_what_cannot_be_done_says_why(tools, model):
    runner.set_task(tools, "Use a newer package.")
    model.author = [lambda box: box.call("report_nothing", summary="it cannot be downloaded")]
    state = runner.take(tools)
    assert (state["outcome"], state["detail"]) == ("kept", "it cannot be downloaded")


def test_a_loop_can_be_told_to_run(tools, model):
    runner.set_task(tools, loop="audit")
    model.author = [lambda box: box.call("report_nothing", summary="all is well")]
    assert runner.take(tools)["loop"] == "audit"


def test_the_queue_has_an_end(tools):
    for number in range(20):
        runner.set_task(tools, f"Task {number}")
    with pytest.raises(ConfigError, match="wait already"):
        runner.set_task(tools, "One more")


def test_a_wait_ends_when_a_task_comes(tools, monkeypatch):
    slept = []

    def sleep(seconds):
        slept.append(seconds)
        runner.set_task(tools, "Now, please.")

    monkeypatch.setattr(watching.time, "sleep", sleep)
    watching._rest([watching._Watched(tools, ())], 600)
    assert len(slept) == 1


def test_a_loop_told_twice_runs_once(tools):
    assert runner.set_task(tools, loop="audit") == runner.set_task(tools, loop="audit")
    assert runner.set_task(tools, "Words") != runner.set_task(tools, "Words")


def test_a_task_is_always_queued_or_a_run(tools):
    task = runner.set_task(tools, loop="audit")
    assert tools.journal.take(task.id, "abc") and not tools.journal.take(task.id, "def")
    assert tools.journal.queued() == ()
    [run] = progress.latest(tools.journal, 5)
    assert (run.id, run.loop, run.outcome) == ("abc", "audit", None)
