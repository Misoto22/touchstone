"""What a run needs from an agent CLI."""

from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path
from typing import Any, Protocol


@dataclass(frozen=True, slots=True)
class Session:
    """One finished model session.

    `failure` is a phrase of ours, never the CLI's words: it is stored, and a
    transcript can hold anything the repository does.
    """

    text: str = ""
    failure: str = ""
    #: `None` is unknown, which is not the same as nothing.
    cost: float | None = None
    tokens_in: int | None = None
    tokens_out: int | None = None

    @property
    def ok(self) -> bool:
        return not self.failure


class Engine(Protocol):
    def author(self, prompt: str, *, tree: Path, commands: tuple[tuple[str, ...], ...]) -> Session:
        """A session that may edit `tree` and run `commands`. Judged by what it leaves there."""

    def review(self, prompt: str, *, tree: Path, schema: dict[str, Any]) -> Session:
        """A read-only session whose `text` is JSON matching `schema`."""
