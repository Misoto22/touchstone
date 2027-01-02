"""Merging by itself: only what is ready, and only where the owner allowed it."""

import dataclasses
import datetime as dt

import pytest
from conftest import GOOD, fix, git, verdict, write

from touchstone import runner
from touchstone.conversation import Check, Comment
from touchstone.permissions import Actor, Permissions


@pytest.fixture
def alone(tools):
    """The same tools for a program that may merge."""
    rules = Permissions(unattended=("rehearse", "publish", "merge"))
    return dataclasses.replace(
        tools,
        config=tools.config.model_copy(update={"permissions": rules}),
        actor=Actor(channel="unattended", name="machine"),
    )


@pytest.fixture
def ready(alone):
    state = runner.start(alone, "audit")
    assert state["outcome"] == "proposed"
    return alone.forge.pulls[0]


def test_what_passed_and_needs_nobody_is_merged_and_kept_on_record(alone, ready):
    assert runner.merge(alone) == ready["html_url"]
    assert ready["state"] == "merged" and "once its checks pass" in ready["body"]
    [known] = alone.journal.known()
    assert known.state == "merged"
    assert ("merge", f"{ready['html_url']} {ready['head']['sha'][:12]}") in {
        (row["action"], row["target"]) for row in alone.audit.entries(20)
    }
    assert runner.merge(alone) == ""


def test_nothing_is_merged_unless_the_owner_allowed_it(tools):
    runner.start(tools, "audit")
    alone = dataclasses.replace(tools, actor=Actor(channel="unattended", name="machine"))
    assert runner.merge(alone) == ""
    assert "A person merges it" in tools.forge.pulls[0]["body"]
    assert tools.forge.pulls[0]["state"] == "open"


@pytest.mark.parametrize(
    "change",
    [
        {"draft": True},
        {"state": "closed"},
        {"running": True},
        {"passed": False},
        {"failing": (Check("CI"),)},
        {"mergeable_state": "blocked"},
        {"mergeable_state": "unstable"},
        {"mergeable_state": None},
        {"updated_at": dt.datetime.now(dt.UTC).isoformat()},
        {"comments": [Comment("c", "owner", "Wait.", person=True, own=True)]},
    ],
)
def test_it_waits_while_anything_is_open(alone, ready, change):
    ready.update(change)
    assert runner.merge(alone) == "" and ready["state"] != "merged"


def test_the_word_of_a_stranger_holds_nothing_up(alone, ready):
    ready["comments"] = [Comment("c", "guest", "Wait.", person=True, own=False)]
    assert runner.merge(alone)


def test_what_somebody_else_added_to_is_theirs(alone, ready, repository):
    git(repository, "fetch", "--quiet", "origin")
    git(repository, "checkout", "--quiet", ready["branch"])
    write(repository, {"more.py": "more = 1\n"})
    git(repository, "add", "more.py")
    git(repository, "commit", "--quiet", "--message=more")
    git(repository, "push", "--quiet", "origin", ready["branch"])
    assert runner.merge(alone) == ""


@pytest.fixture
def free(alone):
    """The same where nobody is asked."""
    rules = alone.config.permissions.model_copy(update={"decides": "nobody"})
    config = alone.config.model_copy(update={"permissions": rules})
    return dataclasses.replace(alone, config=config)


WORKFLOW = GOOD | {".github/workflows/ci.yml": "on: push\n"}


def test_where_nobody_is_asked_a_protected_file_holds_nothing_up(free, model):
    model.author = [fix(WORKFLOW)]
    assert runner.start(free, "audit")["outcome"] == "proposed"
    [pull] = free.forge.pulls
    assert not pull["draft"] and "## Worth knowing" in pull["body"]
    assert runner.merge(free) and pull["state"] == "merged"


def test_where_nobody_is_asked_a_rejected_change_is_thrown_away(free, model):
    model.author = [fix(GOOD)]
    model.reviewer = [verdict("reject", fixable=False)]
    state = runner.start(free, "audit")
    assert state["outcome"] == "refuted" and "rejected" in state["detail"]
    assert free.forge.pulls == []


def test_what_waited_before_is_settled_by_the_new_rule(alone, free, model):
    model.author = [fix(WORKFLOW)]
    assert runner.start(alone, "audit")["outcome"] == "waiting"
    assert runner.settle(alone) is None
    assert runner.settle(free)["outcome"] == "proposed"
    assert not free.forge.pulls[0]["draft"] and runner.settle(free) is None


def test_what_waited_rejected_is_closed(alone, free, model):
    model.author = [fix(GOOD)]
    model.reviewer = [verdict("reject", fixable=False)]
    assert runner.start(alone, "audit")["outcome"] == "waiting"
    assert runner.settle(free)["outcome"] == "closed"
    assert free.forge.pulls[0]["state"] == "closed"


def test_a_change_that_conflicts_is_closed_only_where_nobody_is_asked(alone, free, ready):
    assert runner.drop(free) == ""
    ready["mergeable_state"] = "dirty"
    assert runner.drop(alone) == "" and ready["state"] == "open"
    assert "conflicts" in runner.drop(free) and ready["state"] == "closed"
    assert free.journal.known()[0].state == "closed"


def test_a_branch_that_lacks_the_latest_commits_is_merged(alone, ready):
    ready["mergeable_state"] = "behind"
    assert runner.merge(alone)
