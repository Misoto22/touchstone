"""Merging what Dependabot proposes, one at a time, and only on checks of its final state.

No model takes part. Dependabot writes the change and the project's checks judge
it. One is brought up to date and merged before the next begins, so that two
updates which only fail together never both reach the default branch.
"""

import datetime as dt
import re

from touchstone.config import UPGRADE, ConfigError
from touchstone.conversation import Conversation, Update, is_by_updater
from touchstone.journal import Known
from touchstone.policy import QUIET
from touchstone.records import Task
from touchstone.steps.tools import Tools

#: Times one is asked to catch up with the default branch, before it is merged as it is.
_CATCH_UP = 3
_ASK = "@dependabot rebase"


def choose(tools: Tools, number: str) -> Task:
    """What the owner wants now, whatever `upgrades.automatic` says."""
    if why := tools.config.permissions.why_not("unattended", "merge"):
        raise ConfigError(f"merging by itself is not allowed here: {why}")
    if not number.isdecimal():
        raise ConfigError("name the number of the pull request")
    waiting = (task for task in tools.journal.queued() if task.loop == UPGRADE)
    same = next((task for task in waiting if task.text == number), None)
    return same or tools.journal.queue(UPGRADE, number, tools.actor.name)


def upgrade(tools: Tools) -> tuple[Conversation, Update] | None:
    """The next one that can be merged now. Asks Dependabot to bring one up to date if need be."""
    wanted = {task.text: task for task in tools.journal.queued() if task.loop == UPGRADE}
    rules = tools.config.upgrades
    if not (rules.automatic or wanted):
        return None
    updates = tools.forge.updates()
    for number in wanted.keys() - {str(each.number) for each in updates}:
        # Merged or closed by somebody else in the meantime.
        tools.journal.withdraw(wanted[number].id)
    now = dt.datetime.now(dt.UTC)
    for each in sorted(
        updates,
        key=lambda each: (str(each.number) not in wanted, not each.is_pressing, each.created),
    ):
        rested = (now - dt.datetime.fromisoformat(each.created)).days >= rules.rest_days
        if str(each.number) not in wanted and not (
            rules.automatic and (each.is_pressing or rested)
        ):
            continue
        talk = tools.forge.conversation(each.number)
        if not talk.open or talk.draft or not is_by_updater(talk):
            continue
        if talk.running:
            return None
        if talk.failing:
            continue
        pull = tools.forge.pull(each.number)
        standing = pull.get("mergeable_state") or ""
        asked = sum(comment.own and comment.body.strip() == _ASK for comment in talk.comments)
        if standing in ("behind", "dirty") and asked < _CATCH_UP:
            last = dt.datetime.fromisoformat(pull["updated_at"])
            # Dependabot takes some minutes, and does not say that it began.
            if not asked or (now - last).total_seconds() > 2 * QUIET:
                tools.forge.comment(each.number, _ASK)
            return None
        if standing in ("clean", "behind") and talk.passed:
            return talk, each
    return None


def merged(tools: Tools, each: Update) -> None:
    """Keep it on record as work of the agent that looks after operations."""
    for task in tools.journal.queued():
        if task.loop == UPGRADE and task.text == str(each.number):
            tools.journal.withdraw(task.id)
    title = re.sub(r"^\w+(\([^)]*\))?!?: ", "", each.title)
    reason = "its checks passed, and it closes a known hole" if each.is_pressing else "it passed"
    tools.journal.adopt(
        Known(f"upgrade-{each.number}", title, "", "merged", reason, (), each.number, "devops")
    )
