"""Where a search begins, and what it leaves searched. Shared by whoever searches."""

import time
from collections.abc import Iterable

from touchstone import briefs, subjects
from touchstone.coverage import Standing, read_whole
from touchstone.engines import Session
from touchstone.steps.tools import State, Tools

#: Files named as places to begin.
_SHOWN = 30


def standing(tools: Tools, loop: str, base: str, subject: str = subjects.MAIN) -> Standing:
    files = _files(tools, loop, subject, base)
    return tools.coverage.standing(subjects.key(loop, subject), files, tools.workspace.recent(base))


def places(tools: Tools, state: State) -> str:
    """The part of a task that says where nobody has looked yet."""
    loop, base, subject = state["loop"], state["base"], state.get("subject", subjects.MAIN)
    found = standing(tools, loop, base, subject)
    shown = (found.left or found.done)[:_SHOWN]
    if not shown:
        return ""
    if found.left:
        files = _files(tools, loop, subject, base)
        if not state.get("rehearsal"):
            tools.coverage.offer(subjects.key(loop, subject), {path: files[path] for path in shown})
        why = (
            f"{found.searched} of {len(files)} files were searched before, in the version they have"
            f" now. {len(found.left)} were not. Begin with these, where the focus applies to them;"
            " they are in order, recent changes first. Read a file to its end if you begin it."
            " Follow the code into other files wherever it leads."
        )
    else:
        why = (
            "Every file was searched before in the version it has now. These were searched longest"
            " ago. Look for what an earlier search can have missed, such as faults between files."
        )
    return f"## Where to begin\n\n{why}\n\n" + briefs.quoted("files", "\n".join(shown)) + "\n"


def searched(tools: Tools, state: State, done: Session, *, without: Iterable[str] = ()) -> None:
    """Record what a finished search read, except files it still has suspicions about."""
    examined(tools, state, read_whole(done.calls) - set(without))


def examined(tools: Tools, state: State, paths: Iterable[str]) -> None:
    # A rehearsal leaves its finding for a real run to raise, so it must not
    # say that the place was dealt with.
    if state.get("rehearsal"):
        return
    loop, subject = state["loop"], state.get("subject", subjects.MAIN)
    files = _files(tools, loop, subject, state["base"])
    found = {path: files[path] for path in paths if path in files}
    tools.coverage.search(subjects.key(loop, subject), found, time.time())


def _files(tools: Tools, loop: str, subject: str, base: str) -> dict[str, str]:
    about = subjects.current(tools.config, tools.journal, loop, subject)
    return subjects.scope(tools.config, about, tools.workspace.files(base))
