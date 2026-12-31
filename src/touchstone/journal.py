"""The record of every run, step and finding, in one SQLite file."""

from __future__ import annotations

import datetime as dt
import json
import sqlite3
from collections.abc import Iterator, Mapping
from contextlib import contextmanager
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from touchstone.records import Finding

_SCHEMA = """
CREATE TABLE IF NOT EXISTS runs (
    id TEXT PRIMARY KEY, loop TEXT NOT NULL, started TEXT NOT NULL,
    finished TEXT, outcome TEXT, detail TEXT,
    state TEXT NOT NULL, following TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS steps (
    run TEXT NOT NULL REFERENCES runs(id), name TEXT NOT NULL, started TEXT NOT NULL,
    seconds REAL NOT NULL, result TEXT NOT NULL, detail TEXT NOT NULL,
    cost REAL, tokens_in INTEGER, tokens_out INTEGER, brief TEXT
);
CREATE TABLE IF NOT EXISTS findings (
    id TEXT PRIMARY KEY, run TEXT NOT NULL REFERENCES runs(id), title TEXT NOT NULL,
    risk TEXT NOT NULL, paths TEXT NOT NULL, state TEXT NOT NULL, reason TEXT NOT NULL,
    pull INTEGER, updated TEXT NOT NULL
);
"""

#: States in which a pull request still holds its files.
OPEN = ("proposed", "waiting")


@dataclass(frozen=True, slots=True)
class Known:
    """A finding an author must not raise again, and what became of it."""

    title: str
    state: str
    reason: str
    paths: tuple[str, ...]
    pull: int | None


@dataclass(frozen=True, slots=True)
class Step:
    """What one step did, for the record."""

    name: str
    result: str
    detail: str = ""
    cost: float | None = None
    tokens_in: int | None = None
    tokens_out: int | None = None
    #: A digest of the instructions a model was given.
    brief: str | None = None


@dataclass(frozen=True, slots=True)
class Saved:
    """Where a run stands. An outcome of `None` means it is going, or was cut short."""

    state: dict[str, Any]
    following: str
    outcome: str | None


class Journal:
    def __init__(self, path: Path) -> None:
        path.parent.mkdir(parents=True, exist_ok=True)
        self._path = path
        with self._open() as connection:
            connection.executescript(_SCHEMA)

    def start(self, run: str, loop: str, state: Mapping[str, Any], following: str) -> None:
        with self._open() as connection:
            connection.execute(
                "INSERT INTO runs (id, loop, started, state, following) VALUES (?, ?, ?, ?, ?)",
                (run, loop, _now(), json.dumps(state), following),
            )

    def save(self, run: str, state: Mapping[str, Any], following: str) -> None:
        """Keep what the run knows so far, and which step it does next."""
        with self._open() as connection:
            connection.execute(
                "UPDATE runs SET state = ?, following = ? WHERE id = ?",
                (json.dumps(state), following, run),
            )

    def load(self, run: str) -> Saved | None:
        with self._open() as connection:
            row = connection.execute(
                "SELECT state, following, outcome FROM runs WHERE id = ?", (run,)
            ).fetchone()
        return Saved(json.loads(row[0]), row[1], row[2]) if row else None

    def finish(self, run: str, outcome: str, detail: str) -> None:
        with self._open() as connection:
            connection.execute(
                "UPDATE runs SET finished = ?, outcome = ?, detail = ? WHERE id = ?",
                (_now(), outcome, detail, run),
            )

    def step(self, run: str, step: Step, seconds: float) -> None:
        with self._open() as connection:
            connection.execute(
                "INSERT INTO steps VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                (
                    run,
                    step.name,
                    _now(),
                    round(seconds, 3),
                    step.result,
                    step.detail,
                    step.cost,
                    step.tokens_in,
                    step.tokens_out,
                    step.brief,
                ),
            )

    def settle(
        self,
        run: str,
        finding: Finding,
        paths: tuple[str, ...],
        state: str,
        reason: str,
        pull: int | None = None,
    ) -> None:
        """Record where a finding stands now. The last word replaces earlier ones."""
        with self._open() as connection:
            connection.execute(
                "INSERT INTO findings VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)"
                " ON CONFLICT(id) DO UPDATE SET run = excluded.run, risk = excluded.risk,"
                " paths = excluded.paths, state = excluded.state, reason = excluded.reason,"
                " pull = excluded.pull, updated = excluded.updated",
                (
                    finding.id,
                    run,
                    finding.title,
                    finding.risk,
                    json.dumps(paths),
                    state,
                    reason,
                    pull,
                    _now(),
                ),
            )

    def known(self) -> tuple[Known, ...]:
        with self._open() as connection:
            rows = connection.execute(
                "SELECT title, state, reason, paths, pull FROM findings ORDER BY updated DESC"
            ).fetchall()
        return tuple(
            Known(title, state, reason, tuple(json.loads(paths)), pull)
            for title, state, reason, paths, pull in rows
        )

    def runs(self, limit: int = 20) -> list[sqlite3.Row]:
        """The latest runs with their total time, cost and tokens."""
        with self._open() as connection:
            connection.row_factory = sqlite3.Row
            # A total over a step whose cost is unknown would be a wrong total,
            # so it is left empty. Only steps that ran a model carry a brief.
            return connection.execute(
                "SELECT runs.*, SUM(seconds) AS seconds, SUM(tokens_in) AS tokens_in,"
                " SUM(tokens_out) AS tokens_out,"
                " CASE WHEN SUM(brief IS NOT NULL AND cost IS NULL) THEN NULL"
                " ELSE SUM(cost) END AS cost"
                " FROM runs LEFT JOIN steps ON steps.run = runs.id"
                " GROUP BY runs.id ORDER BY runs.started DESC LIMIT ?",
                (limit,),
            ).fetchall()

    @contextmanager
    def _open(self) -> Iterator[sqlite3.Connection]:
        connection = sqlite3.connect(self._path, timeout=30)
        try:
            with connection:
                yield connection
        finally:
            connection.close()


def _now() -> str:
    return dt.datetime.now(dt.UTC).isoformat(timespec="milliseconds")
