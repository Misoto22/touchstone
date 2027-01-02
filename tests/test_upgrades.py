"""Updates of packages: merged on their checks alone, and only where that was allowed."""

import dataclasses
import datetime as dt

import pytest
from conftest import git, write

from touchstone import runner
from touchstone.config import UPGRADE, ConfigError, Upgrades
from touchstone.conversation import Check
from touchstone.permissions import Actor, Permissions

OLD = (dt.datetime.now(dt.UTC) - dt.timedelta(days=9)).isoformat()
BOT = "49699333+dependabot[bot]@users.noreply.github.com"


def allow(tools, **upgrades):
    rules = Permissions(unattended=("rehearse", "publish", "merge"))
    changes = {"permissions": rules, "upgrades": Upgrades(**upgrades)}
    return dataclasses.replace(
        tools,
        config=tools.config.model_copy(update=changes),
        actor=Actor(channel="unattended", name="machine"),
    )


@pytest.fixture
def propose(tools, repository):
    def make(name, *, mail=BOT, **more):
        branch = f"dependabot/uv/{name}"
        git(repository, "checkout", "--quiet", "-B", branch, "main")
        write(repository, {"lock": name})
        git(repository, "add", "lock")
        git(repository, "-c", f"user.email={mail}", "commit", "--quiet", "--message=up")
        # The helper names an author of its own, which comes first.
        git(repository, "commit", "--quiet", "--amend", "--no-edit", f"--author=d <{mail}>")
        git(repository, "push", "--quiet", "origin", branch)
        pulls = tools.forge.pulls
        pulls.append(
            {
                "number": len(pulls) + 1,
                "branch": branch,
                "title": f"chore(deps): bump {name} from 1 to 2",
                "html_url": f"https://github.com/someone/project/pull/{len(pulls) + 1}",
                "state": "open",
                "draft": False,
                "body": "",
                "head": {"sha": ""},
                "mergeable_state": "clean",
                "created_at": OLD,
                "updated_at": OLD,
                "pressing": False,
            }
            | more
        )
        return pulls[-1]

    return make


def test_nothing_is_upgraded_unless_the_owner_said_so(tools, propose):
    pull = propose("left")
    assert runner.upgrade(allow(tools)) == "" and pull["state"] == "open"


def test_one_that_closes_a_hole_goes_first_and_does_not_wait(tools, propose):
    now = dt.datetime.now(dt.UTC).isoformat()
    usual, hole = propose("left"), propose("right", pressing=True, created_at=now)
    fresh = propose("middle", created_at=now)
    may = allow(tools, automatic=True)
    assert runner.upgrade(may) == hole["html_url"]
    assert runner.upgrade(may) == usual["html_url"]
    assert runner.upgrade(may) == "" and fresh["state"] == "open"
    assert {each.title for each in tools.journal.known()} == {
        "bump right from 1 to 2",
        "bump left from 1 to 2",
    }


@pytest.mark.parametrize(
    "change", [{"failing": (Check("CI"),)}, {"running": True}, {"mergeable_state": "blocked"}]
)
def test_what_its_checks_do_not_support_stays_open(tools, propose, change):
    pull = propose("left", **change)
    assert runner.upgrade(allow(tools, automatic=True)) == "" and pull["state"] == "open"


def test_what_somebody_else_added_to_is_theirs(tools, propose):
    propose("left", mail="guest@example.com")
    assert runner.upgrade(allow(tools, automatic=True)) == ""


def test_one_that_is_behind_is_brought_up_to_date_first(tools, propose):
    pull = propose("left", mergeable_state="behind")
    may = allow(tools, automatic=True)
    assert runner.upgrade(may) == "" and tools.forge.said == ["@dependabot rebase"]
    pull["mergeable_state"] = "clean"
    assert runner.upgrade(may) == pull["html_url"]


def test_the_owner_chooses_one_by_hand(tools, propose):
    now = dt.datetime.now(dt.UTC).isoformat()
    propose("left")
    chosen = propose("right", created_at=now)
    may = allow(tools)
    owner = dataclasses.replace(may, actor=tools.actor)
    runner.set_task(owner, "2", loop=UPGRADE)
    assert runner.set_task(owner, "2", loop=UPGRADE) == tools.journal.queued()[0]
    assert runner.take(may) is None
    assert runner.upgrade(may) == chosen["html_url"]
    assert not tools.journal.queued() and runner.upgrade(may) == ""
    with pytest.raises(ConfigError):
        runner.set_task(owner, "the second", loop=UPGRADE)
