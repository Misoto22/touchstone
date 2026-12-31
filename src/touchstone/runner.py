"""Starting a run on this machine, and continuing one that waits for a person."""

from __future__ import annotations

import fcntl
import os
import secrets
from collections.abc import Callable, Iterator
from contextlib import contextmanager
from functools import partial
from pathlib import Path
from typing import Literal

from touchstone import engines
from touchstone.command import run as run_command
from touchstone.config import FILE, Config, ConfigError, load
from touchstone.forge import ForgeError, GitHub
from touchstone.journal import Journal, Saved
from touchstone.pipeline import FIRST, advance, perform
from touchstone.steps.publish import decide
from touchstone.steps.tools import State, Tools
from touchstone.workspace import Workspace, WorkspaceError


class Busy(RuntimeError):
    """Another run holds this repository's state."""


def state_directory(config: Config) -> Path:
    override = os.environ.get("TOUCHSTONE_STATE")
    if override:
        return Path(override)
    home = Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local" / "state")
    return home / "touchstone" / config.project.repository.replace("/", "--")


def repository(start: Path) -> Path:
    result = run_command(["git", "rev-parse", "--show-toplevel"], cwd=start)
    if not result.ok:
        raise ConfigError(f"{start} is not inside a Git repository")
    return Path(result.stdout.strip())


def assemble(root: Path) -> Tools:
    config = load(root / FILE)
    return Tools(
        config=config,
        workspace=Workspace(root, config.project.branch),
        author=engines.build(config.engine.author),
        reviewer=engines.build(config.engine.reviewer or config.engine.author),
        forge=GitHub(config.project.repository),
        journal=Journal(state_directory(config) / "journal.sqlite"),
    )


def start(tools: Tools, loop: str, *, rehearsal: bool = False) -> State:
    if loop not in tools.config.loop:
        known = ", ".join(sorted(tools.config.loop))
        raise ConfigError(f"there is no loop {loop!r}; the configuration has {known}")
    state = State(run=secrets.token_hex(6), loop=loop, rehearsal=rehearsal)
    with _exclusive(state_directory(tools.config)):
        tools.journal.start(state["run"], loop, state, FIRST)
        return _drive(tools, state["run"], partial(advance, tools, state, FIRST))


def resume(tools: Tools, run: str) -> State:
    """Continue a run that an error or a crash cut short, from the step it was in."""
    with _exclusive(state_directory(tools.config)):
        saved = _saved(tools, run)
        if saved.outcome not in (None, "error"):
            raise ConfigError(f"run {run} is over: {saved.outcome}")
        state = State(**saved.state)
        return _drive(tools, run, partial(advance, tools, state, saved.following))


def answer(
    tools: Tools, run: str, decision: Literal["approve", "close"], reason: str = ""
) -> State:
    with _exclusive(state_directory(tools.config)):
        saved = _saved(tools, run)
        if saved.outcome != "waiting":
            raise ConfigError(f"run {run} is not waiting for an answer")
        step = partial(decide, answer=decision, reason=reason)
        try:
            state = perform(tools, State(**saved.state), step)
        except ForgeError as error:
            # Still waiting: nothing was decided on GitHub, so it can be asked again.
            return State(run=run, outcome="error", detail=str(error))
        return _finish(tools, run, state)


def _saved(tools: Tools, run: str) -> Saved:
    saved = tools.journal.load(run)
    if saved is None:
        raise ConfigError(f"there is no run {run}")
    return saved


def _drive(tools: Tools, run: str, work: Callable[[], State]) -> State:
    """Do the work, and always write down how it went."""
    try:
        state = work()
    except (WorkspaceError, ForgeError) as error:
        tools.journal.finish(run, "error", str(error))
        return State(run=run, outcome="error", detail=str(error))
    except BaseException as error:
        # Named, so that a run cut short never looks like one still going.
        tools.journal.finish(run, "error", type(error).__name__)
        raise
    return _finish(tools, run, state)


def _finish(tools: Tools, run: str, state: State) -> State:
    tools.journal.save(run, state, "")
    tools.journal.finish(run, state["outcome"], state["detail"])
    return state


@contextmanager
def _exclusive(directory: Path) -> Iterator[None]:
    """One run at a time for each repository. The lock ends with the process."""
    directory.mkdir(parents=True, exist_ok=True)
    with (directory / "lock").open("w") as handle:
        try:
            fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise Busy("another run is in progress for this repository") from None
        yield
