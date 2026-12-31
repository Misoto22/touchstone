"""What the steps work with, assembled once per run."""

from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path
from typing import Any, Protocol, TypedDict

from touchstone.command import Result, run
from touchstone.config import Command, Config
from touchstone.engines.base import Engine
from touchstone.journal import Journal
from touchstone.workspace import Workspace


class Forge(Protocol):
    def find(self, branch: str) -> dict[str, Any] | None: ...
    def open(
        self, *, branch: str, base: str, title: str, body: str, draft: bool
    ) -> dict[str, Any]: ...
    def pull(self, number: int) -> dict[str, Any]: ...
    def ready(self, number: int) -> None: ...
    def close(self, number: int) -> None: ...


@dataclass(frozen=True, slots=True)
class Tools:
    config: Config
    workspace: Workspace
    author: Engine
    reviewer: Engine
    forge: Forge
    journal: Journal
    #: Who commits.
    identity: tuple[str, str] = ("Touchstone", "touchstone@users.noreply.github.com")


class State(TypedDict, total=False):
    """Plain JSON values, so that a checkpoint or a later stage can carry them.

    Steps turn them back into records, which validates them again.
    """

    run: str
    loop: str
    rehearsal: bool
    base: str
    finding: dict[str, Any]
    candidate: dict[str, Any]
    proof: dict[str, Any]
    review: dict[str, Any] | None
    published: dict[str, Any]
    #: Set once the run is over.
    outcome: str
    detail: str


def project(tools: Tools, tree: Path, command: Command) -> Result:
    """Run one of the project's own commands. It gets no credential."""
    return run(command, cwd=tree, timeout=tools.config.project.timeout)


def prepare(tools: Tools, tree: Path) -> str:
    """Run the project's setup. Returns why it failed, or nothing."""
    for command in tools.config.project.setup:
        result = project(tools, tree, command)
        if not result.ok:
            return f"`{' '.join(command)}` {ending(result)}"
    return ""


def ending(result: Result) -> str:
    """How a command ended, without its output, which can hold anything."""
    return "ran out of time" if result.timed_out else f"exited with {result.code}"
