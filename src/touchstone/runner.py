"""Starting a run on this machine, and continuing one that waits for a person."""

from __future__ import annotations

import fcntl
import os
import secrets
from collections.abc import Iterator
from contextlib import contextmanager
from pathlib import Path
from typing import Any, Literal

from langgraph.checkpoint.sqlite import SqliteSaver
from langgraph.types import Command

from touchstone import engines
from touchstone.command import run as run_command
from touchstone.config import FILE, Config, ConfigError, load
from touchstone.forge import ForgeError, GitHub
from touchstone.journal import Journal
from touchstone.pipeline import build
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
    run = secrets.token_hex(6)
    with _exclusive(state_directory(tools.config)):
        tools.journal.start(run, loop)
        return _drive(tools, run, State(run=run, loop=loop, rehearsal=rehearsal))


def answer(
    tools: Tools, run: str, decision: Literal["approve", "close"], reason: str = ""
) -> State:
    with _exclusive(state_directory(tools.config)):
        return _drive(tools, run, Command(resume={"answer": decision, "reason": reason}))


def _drive(tools: Tools, run: str, given: State | Command) -> State:
    """Run the graph until it ends or waits, and always write down how it went."""
    path = state_directory(tools.config) / "checkpoints.sqlite"
    thread = {"configurable": {"thread_id": run}}
    with SqliteSaver.from_conn_string(str(path)) as saver:
        graph = build(tools).compile(checkpointer=saver)
        if isinstance(given, Command) and not graph.get_state(thread).interrupts:
            raise ConfigError(f"run {run} is not waiting for an answer")
        try:
            graph.invoke(given, thread)
        except (WorkspaceError, ForgeError) as error:
            tools.journal.finish(run, "error", str(error))
            return State(run=run, outcome="error", detail=str(error))
        except BaseException as error:
            # Named, so that a run cut short never looks like one still going.
            tools.journal.finish(run, "error", type(error).__name__)
            raise
        snapshot = graph.get_state(thread)
    final: dict[str, Any] = dict(snapshot.values)
    if snapshot.interrupts:
        final["outcome"] = "waiting"
    tools.journal.finish(run, final["outcome"], final["detail"])
    return State(**final)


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
