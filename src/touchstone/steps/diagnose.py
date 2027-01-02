"""Hand over what fails on the default branch. GitHub or the tests say it, so no model searches."""

import hashlib
import re
import time

from touchstone.journal import OPEN, Step
from touchstone.records import Suspect
from touchstone.steps.soundness import unsound
from touchstone.steps.tools import State, Tools

#: Failed checks whose logs the author is shown.
_CHECKS = 3
_WORKFLOWS = ".github/workflows/"


def diagnose(tools: Tools, state: State) -> tuple[State, Step]:
    loop = state["loop"]
    for known in tools.journal.known():
        if known.loop == loop and known.state in OPEN:
            # Until it is merged, the default branch goes on failing for the same reason.
            return _end("duplicate", f"pull request {known.pull} may mend it already")
    found = [(check, tools.forge.log(check)) for check in tools.forge.broken(state["base"])]
    logs = {check.name: log for check, log in found if log is not None}
    if not logs and (problem := unsound(tools, state["base"])):
        # GitHub has not seen it yet, and will with the next push.
        logs = {"tests": problem}
    if not logs:
        return _end("clean", "no check fails on the default branch")
    marks = {f"check {name}": _mark(log) for name, log in logs.items()}
    if not tools.coverage.standing(loop, marks, ()).left:
        return _end("clean", "what fails was looked into before, and fails in the same way")
    shown = list(logs.items())[:_CHECKS]
    more = list(logs)[_CHECKS:]
    reason = "\n\n".join(f"{name}:\n{log}" for name, log in shown)
    suspect = Suspect(
        title=f"{', '.join(logs)} on {tools.config.project.branch}"[:300],
        paths=(_WORKFLOWS,),
        reason=reason + (f"\n\nAlso failing: {', '.join(more)}" if more else ""),
    )
    update: State = {"suspects": [suspect.model_dump(mode="json")], "failures": marks}
    return update, Step("scout", "ok", suspect.title)


def dealt_with(tools: Tools, state: State) -> None:
    """Remember the failures, once an author has come to a result about them."""
    if state.get("failures") and not state.get("rehearsal"):
        tools.coverage.search(state["loop"], state["failures"], time.time())


def _mark(log: str) -> str:
    """The same for the same failure, whatever run and time it is from."""
    # All of it: the line that GitHub marks as the error often only names an exit code.
    return hashlib.sha256(re.sub(r"[0-9a-f]*\d[0-9a-f]*", "", log).encode()).hexdigest()


def _end(outcome: str, detail: str) -> tuple[State, Step]:
    return {"outcome": outcome, "detail": detail}, Step("scout", outcome, detail)
