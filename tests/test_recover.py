"""Runs whose process was killed, as by a restart of the machine."""

import pytest
from conftest import fix

from touchstone import runner
from touchstone.config import ConfigError


class Killed(BaseException):
    """Stands for a signal that leaves no time to write anything down."""


@pytest.fixture
def kill(tools, monkeypatch):
    """Let something run into a kill at the moment `where` is called."""

    def during(where, name, work):
        def die(*arguments, **named):
            raise Killed

        finish = tools.journal.finish

        def unless_killed(run, outcome, detail):
            if detail != "Killed":
                finish(run, outcome, detail)

        with monkeypatch.context() as patch:
            patch.setattr(where, name, die)
            patch.setattr(tools.journal, "finish", unless_killed)
            with pytest.raises(Killed):
                work()

    return during


def test_a_killed_run_goes_on_without_paying_the_author_again(tools, model, kill):
    runner.set_task(tools, "Make `last` work.")
    kill(tools.forge, "open", lambda: runner.take(tools))
    [run] = tools.journal.runs()
    assert run["outcome"] is None

    state = runner.recover(tools)
    assert (state["run"], state["outcome"]) == (run["id"], "proposed")
    assert model.roles() == ["author", "reviewer"]
    assert len(tools.forge.pulls) == 1 and not tools.journal.queued()
    assert runner.recover(tools) is None


def test_a_run_that_is_killed_twice_is_left_to_a_person(tools, model, kill):
    kill(model, "session", lambda: runner.start(tools, "audit"))
    kill(model, "session", lambda: runner.recover(tools))
    assert runner.recover(tools) is None
    [run] = tools.journal.runs()
    assert (run["outcome"], run["detail"]) == ("error", "its process was killed")
    model.author = [fix()]
    assert runner.resume(tools, run["id"])["outcome"] == "proposed"


def test_a_task_killed_before_anything_was_kept_waits_again(tools, kill):
    task = runner.set_task(tools, "Make `last` work.")
    kill(runner.graph, "build", lambda: runner.take(tools))
    assert not tools.journal.queued()
    assert runner.recover(tools) is None
    assert [queued.id for queued in tools.journal.queued()] == [task.id]
    [run] = tools.journal.runs()
    with pytest.raises(ConfigError, match="before anything was kept"):
        runner.resume(tools, run["id"])
    assert runner.take(tools)["outcome"] == "proposed"
