"""Fix the commit that the whole run is about, and bring what is known up to date."""

import dataclasses

from touchstone.conversation import last_word
from touchstone.journal import OPEN, Step
from touchstone.steps.tools import State, Tools, trusted

#: Closed pull requests asked for a reason at once. A new machine meets all of them.
_REASONS = 20


def observe(tools: Tools, state: State) -> tuple[State, Step]:
    learn(tools)
    waiting = [finding for finding in tools.journal.known() if finding.state in OPEN]
    limit = tools.config.limits.open_pulls
    # Whoever sets a task wants it done, however much waits already.
    asked = state.get("rehearsal") or state.get("task")
    if len(waiting) >= limit and not asked:
        detail = f"{len(waiting)} pull requests wait for you, and the limit is {limit}"
        return {"outcome": "full", "detail": detail}, Step("observe", "full", detail)

    base = tools.workspace.fetch()
    count = index(tools, base)
    return {"base": base, "attempt": 0, "feedback": ""}, Step(
        "observe", "ok", f"{base[:12]}, {count} passages to recall"
    )


def learn(tools: Tools) -> None:
    """Take over from GitHub what became of the findings.

    GitHub has the last word on it. It is also the only memory that a machine
    which is thrown away after each run has.
    """
    asked = 0
    for known in tools.forge.findings(tools.journal.known()):
        if known.state == "closed" and known.pull and asked < _REASONS:
            asked += 1
            reason = last_word(tools.forge.conversation(known.pull), trusted(tools))
            known = dataclasses.replace(known, reason=reason or known.reason)
        tools.journal.adopt(known)


def index(tools: Tools, base: str) -> int:
    """Make the past and the project's documents searchable."""
    passages = [finding.passage for finding in tools.journal.known()]
    with tools.workspace.tree(base) as tree:
        return tools.memory.index(passages, tree, tools.config.permissions.files)
