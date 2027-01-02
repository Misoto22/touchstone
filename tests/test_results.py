"""What the loops came to, counted from real runs."""

import dataclasses
import json

from conftest import GOOD, TEST, fix, verdict

from touchstone import results, runner
from touchstone.conversation import Comment
from touchstone.engines import Session
from touchstone.journal import Known

VACUOUS = TEST.replace("last([1, 2]), 2", "1, 1")


def moved(tools, state, reason="it was closed on GitHub"):
    """GitHub says that somebody merged or closed the first pull request."""
    [known] = [known for known in tools.journal.known() if known.pull == 1]
    tools.forge.news = (dataclasses.replace(known, state=state, reason=reason),)
    tools.forge.pulls[0]["state"] = "closed"


def audit(tools, days=30):
    [measured] = results.measure(tools.journal, days)
    return measured


def test_nothing_is_claimed_before_anybody_decided(tools):
    assert results.describe(results.measure(tools.journal, 30), 30) == [
        "nothing ran in the last 30 days"
    ]
    runner.start(tools, "audit")
    found = audit(tools)
    assert (found["pulls"], found["open"], found["merge_rate"]) == (1, 1, None)
    assert "none decided yet" in "\n".join(results.describe([found], 30))


def test_use_counts_fruitless_runs_and_follow_ups(tools, model):
    runner.start(tools, "audit")
    model.author = [lambda box: box.call("report_nothing", summary="Because.")]
    say = Comment("c", "owner", "Why?", person=True, own=True)
    tools.forge.pulls[0]["comments"] = [say]
    assert runner.follow_up(tools)["outcome"] == "kept"
    assert runner.start(tools, "audit")["outcome"] == "clean"
    moved(tools, "merged")
    runner.start(tools, "audit")

    found = audit(tools)
    assert (found["runs"], found["follow_ups"], found["merged"]) == (3, 1, 1)
    assert found["merge_rate"] == 1
    # Author and reviewer, then one author session in each of the other three.
    assert found["tokens"] == found["tokens_per_merge"] == 5 * 15
    assert found["cost"] == found["cost_per_merge"] == 2.5


def test_an_unknown_price_is_not_taken_for_nothing(tools, model):
    model.failures = [Session(failure="the claude session failed")]
    runner.start(tools, "audit")
    assert audit(tools)["cost"] is None


def test_the_reason_for_declining_is_learned_from_github_and_told_to_models(tools, model):
    runner.start(tools, "audit")
    tools.forge.pulls[0]["comments"] = [
        Comment("a", "owner", "Callers rely\non the error.", person=True, own=False),
        Comment("b", "stranger", "Buy this.", person=True, own=False),
    ]
    moved(tools, "closed")
    model.author = [fix(GOOD, title="last() reads past the end again")]
    runner.start(tools, "audit")
    assert "(closed: Callers rely on the error.)" in model.tasks[-1][1]
    found = audit(tools)
    assert (found["declined"], found["merge_rate"]) == (1, 0)
    assert found["reasons"][0]["reason"] == "Callers rely on the error."


def test_findings_from_another_machine_count_for_their_loop(tools):
    tools.forge.news = (
        Known("abc", "Other", "", "merged", "it was merged", ("x.py",), 7, "audit"),
    )
    runner.start(tools, "audit")
    assert (audit(tools)["pulls"], audit(tools)["merged"]) == (2, 1)


def test_refuted_findings_are_no_pull_requests(tools, model):
    model.author = [fix(GOOD | {"tests/test_last.py": VACUOUS})]
    model.reviewer = [verdict("approve")]
    runner.start(tools, "audit")
    found = audit(tools)
    assert found["pulls"] == 0
    json.dumps(found)
