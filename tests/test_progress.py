import subprocess

import pytest
from conftest import fix, submit, verdict

from touchstone import runner
from touchstone.conversation import Comment
from touchstone.engines import Session
from touchstone.journal import Journal
from touchstone.progress import latest


def states(progress):
    return {stage.name: stage.state for stage in progress.stages}


def test_a_run_is_seen_while_it_goes_on(tools, model):
    """Looked at from inside a session, as the service does from another process."""
    seen = []

    def work(box):
        box.call("read_file", path="code_under_test.py")
        seen.append(latest(Journal(tools.journal.path), 5)[0])
        fix()(box)

    model.author = [work]
    runner.start(tools, "audit")
    [during] = seen
    assert during.outcome is None and during.finished is None and during.fine
    assert (during.tool, during.target, during.calls) == ("read_file", "code_under_test.py", 1)
    assert states(during)["observe"] == "done"
    assert states(during)["repair"] == "running"
    assert states(during)["publish"] == "ahead"

    after = latest(tools.journal, 5)[0]
    assert after.outcome == "proposed" and after.pull == 1 and after.tool == ""
    assert set(states(after).values()) == {"done"}
    assert tools.journal.live() == {}


def test_a_change_that_is_sent_back_has_its_later_steps_ahead_again(tools, model):
    seen = []

    def again(box):
        seen.append(latest(tools.journal, 1)[0])
        submit()(box)

    model.author = [fix(), again]
    model.reviewer = [verdict("reject", "Not yet.", fixable=True), verdict("approve")]
    runner.start(tools, "audit")
    [during] = seen
    assert during.attempts == 2
    assert states(during)["repair"] == "running"
    assert states(during)["reproduce"] == states(during)["review"] == "ahead"
    # What was done before it was sent back is not forgotten.
    rounds = {stage.name: stage.rounds for stage in during.stages}
    assert (rounds["observe"], rounds["repair"], rounds["review"]) == (1, 2, 1)
    assert rounds["publish"] == 0


def test_a_step_that_ended_a_run_badly_is_marked(tools, model):
    model.failures = [Session(failure="the claude session failed")]
    runner.start(tools, "audit")
    run = latest(tools.journal, 1)[0]
    assert not run.fine
    assert states(run)["repair"] == "failed"
    assert states(run)["verify"] == "skipped"


def test_a_killed_run_does_not_look_as_if_it_went_on(tools):
    gone = subprocess.Popen(["true"])
    gone.wait()
    tools.journal.start("lost", "audit")
    tools.journal.begin("lost", "repair")
    with tools.journal._open() as connection:
        connection.execute("UPDATE live SET process = ?", (gone.pid,))
    run = latest(tools.journal, 1)[0]
    assert run.outcome == "interrupted" and not run.fine


def test_a_resumed_run_goes_on_again(tools, model):
    seen = []

    def work(box):
        seen.append(latest(tools.journal, 1)[0])
        fix()(box)

    model.author = [work]
    model.failures = [Session(failure="used up", exhausted=True, allowance={"five_hour": 0.9})]
    run = runner.start(tools, "audit")["run"]
    paused = latest(tools.journal, 1)[0]
    assert paused.outcome == "paused" and paused.fine
    assert [(row["period"], row["used"]) for row in tools.journal.allowance()] == [
        ("five_hour", 0.9)
    ]
    runner.resume(tools, run)
    assert seen[0].outcome is None and states(seen[0])["repair"] == "running"


def test_a_follow_up_has_its_own_steps(tools, model):
    runner.start(tools, "audit")
    tools.forge.pulls[0]["comments"] = [Comment("c", "owner", "Why?", person=True, own=True)]
    model.author = [lambda box: box.call("report_nothing", summary="Because.")]
    runner.follow_up(tools)
    run = latest(tools.journal, 1)[0]
    assert run.follows == 1 and run.outcome == "kept"
    assert states(run)["revisit"] == states(run)["respond"] == "done"
    assert states(run)["update"] == "skipped"


def test_steps_say_when_they_began_and_what_they_usually_take(tools):
    from touchstone.journal import Step

    for seconds in (10.0, 20.0, 60.0):
        tools.journal.start(f"r{seconds}", "audit")
        tools.journal.step(f"r{seconds}", Step("observe", "ok"), seconds)
        tools.journal.finish(f"r{seconds}", "clean", "nothing")
    assert tools.journal.usual("audit") == {"observe": 20.0}
    run = latest(tools.journal, 1)[0]
    assert run.stages[0].usual == 20.0
    assert run.stages[0].started < run.started, "a minute before it was written down"


@pytest.mark.parametrize("loop", ["other"])
def test_another_loop_says_nothing_about_this_one(tools, loop):
    assert tools.journal.usual(loop) == {}
