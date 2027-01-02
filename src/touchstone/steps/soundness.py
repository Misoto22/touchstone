"""Whether the project's own tests pass on the default branch, before anything is changed.

No repair can be proven while they fail, so that a model would work for nothing.
GitHub tells it only after a push, and tests can go wrong by themselves, as when
a date in them has passed.
"""

import datetime as dt
import time

from touchstone.command import Result
from touchstone.steps.tools import Tools, ending, prepare, project, warm_up

#: Under this name coverage keeps when they passed. No loop can be called so.
_KEPT = "the default branch"
#: Characters of the output of failed tests, whose end names them.
_OUTPUT = 6_000


def unsound(tools: Tools, base: str) -> str:
    """What fails on `base` as it is, or nothing. Once they passed, they count for the day."""
    if tools.config.sandbox.kind == "github":
        return ""
    today = {_KEPT: f"{base} {dt.datetime.now(dt.UTC).date()}"}
    if not tools.coverage.standing(_KEPT, today, ()).left:
        return ""
    warm_up(tools, base)
    with tools.workspace.tree(base) as tree:
        problem = prepare(tools, tree, base)
        if problem:
            return f"preparing the project fails: {problem}"
        for command in (tools.config.project.test, *tools.config.project.checks):
            result = project(tools, tree, command)
            if not result.ok:
                return f"`{' '.join(command)}` {ending(result)}\n{_shown(result)}"
    tools.coverage.search(_KEPT, today, time.time())
    return ""


def _shown(result: Result) -> str:
    return (result.stdout + result.stderr).strip()[-_OUTPUT:]
