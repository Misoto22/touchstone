"""Fix the commit that the whole run is about."""

from __future__ import annotations

from touchstone.journal import Step
from touchstone.steps.tools import State, Tools


def observe(tools: Tools, state: State) -> tuple[State, Step]:
    base = tools.workspace.fetch()
    return {"base": base}, Step("observe", "ok", base)
