"""The models, each through the official program of its maker.

The program owns the login and the conversation. We own everything around it:
the instructions, the tools, and the limits. No login is ever read here.
"""

import json
import sys
import tempfile
from collections.abc import Iterator, Mapping
from contextlib import contextmanager
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Protocol

from touchstone import toolserver
from touchstone.prices import Tokens
from touchstone.records import Call
from touchstone.toolbox import Desk, Report


@dataclass(frozen=True, slots=True)
class Session:
    """One finished model session.

    `failure` is a phrase of ours, never the program's words: it is stored, and a
    transcript can hold anything the repository does.
    """

    report: Report | None = None
    failure: str = ""
    model: str = ""
    #: Whose program ran it.
    provider: str = ""
    #: Names the wording of its brief.
    brief: str = ""
    #: `None` is unknown, which is not the same as nothing.
    cost: float | None = None
    tokens_in: int | None = None
    tokens_out: int | None = None
    #: The same by how each is charged, where the program says so.
    tokens: Tokens | None = None
    calls: tuple[Call, ...] = ()
    #: The login has no allowance left. Nothing is wrong, and later it works.
    exhausted: bool = False
    #: The share of each subscription window that is used, as last heard.
    allowance: Mapping[str, float] = field(default_factory=dict)


class Engine(Protocol):
    def session(self, instructions: str, task: str, desk: Desk) -> Session:
        """Let a model work at `desk` until it reports or runs into a limit."""


@dataclass(frozen=True, slots=True)
class Office:
    """Where one session works, and what it leaves there."""

    _inside: Path
    #: An empty place to run the program in, so that nothing it reads from its
    #: surroundings comes from the repository.
    work: Path

    @property
    def server(self) -> dict[str, Any]:
        """How the program starts our tools."""
        arguments = ["-m", "touchstone.toolserver", str(self._inside)]
        return {"command": sys.executable, "args": arguments}

    def report(self) -> Report | None:
        text = self._read(toolserver.REPORT)
        return Report.model_validate_json(text) if text else None

    def calls(self) -> tuple[Call, ...]:
        lines = self._read(toolserver.CALLS).splitlines()
        return tuple(Call.model_validate_json(line) for line in lines)

    def _read(self, name: str) -> str:
        path = self._inside / name
        return path.read_text(encoding="utf-8") if path.exists() else ""


@contextmanager
def office(desk: Desk) -> Iterator[Office]:
    with tempfile.TemporaryDirectory(prefix="touchstone-") as directory:
        made = Office(Path(directory) / "office", Path(directory) / "work")
        made._inside.mkdir()
        made.work.mkdir()
        (made._inside / toolserver.DESK).write_text(desk.model_dump_json(), encoding="utf-8")
        yield made


def event(text: str) -> dict[str, Any]:
    """One line a program prints, or nothing where it is not an event."""
    try:
        told = json.loads(text)
    except json.JSONDecodeError:
        return {}
    return told if isinstance(told, dict) else {}


def patience(desk: Desk) -> int:
    """Seconds a tool call may take, which can run the whole test suite."""
    return int(desk.project.timeout) + 60
