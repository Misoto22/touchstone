"""Which session was begun for which failure, gap or audit of a CI, so that a page can show it."""

import datetime as dt
import sqlite3
from collections.abc import Callable, Iterator
from contextlib import contextmanager
from pathlib import Path
from typing import Literal

from touchstone.records import Record

_SCHEMA = """
CREATE TABLE IF NOT EXISTS helpers (
    id INTEGER PRIMARY KEY AUTOINCREMENT, at TEXT NOT NULL, repository TEXT NOT NULL,
    task TEXT NOT NULL, run INTEGER NOT NULL, about TEXT NOT NULL, machine TEXT NOT NULL,
    provider TEXT NOT NULL, session TEXT NOT NULL, number INTEGER
);
"""
_KEPT = 300

Task = Literal["mend", "audit", "set_up", "finding"]


class Helper(Record):
    at: str
    repository: str
    task: Task
    #: The run that failed, or 0.
    run: int = 0
    #: The workflow, the gap, or the title of a finding.
    about: str = ""
    machine: str
    provider: str
    #: Empty while it waits for its machine.
    session: str
    #: It began by itself, because its owner lets failures be handled.
    is_automatic: bool = False


class Helpers:
    def __init__(self, path: Path) -> None:
        self._path = path
        #: Told of each that waited and was begun then: its machine, provider, id and task.
        self.begun: Callable[[str, str, str, str], None] = lambda *_: None
        path.parent.mkdir(parents=True, exist_ok=True)
        with self._open() as db:
            db.execute("PRAGMA journal_mode = WAL")
            db.executescript(_SCHEMA)

    def add(self, helper: Helper, number: int | None) -> None:
        names = ("at", "repository", "task", "run", "about", "machine", "provider", "session")
        with self._open() as db:
            db.execute(
                f"INSERT INTO helpers ({', '.join(names)}, number)"
                f" VALUES ({', '.join('?' * (len(names) + 1))})",
                (*(getattr(helper, name) for name in names), number),
            )
            db.execute(
                "DELETE FROM helpers WHERE id NOT IN"
                " (SELECT id FROM helpers ORDER BY id DESC LIMIT ?)",
                (_KEPT,),
            )

    def settled(self, number: int, session: str, state: str, problem: str) -> None:
        """What waited was begun, or never will be."""
        with self._open() as db:
            if session:
                row = db.execute("SELECT * FROM helpers WHERE number = ?", (number,)).fetchone()
                db.execute(
                    "UPDATE helpers SET session = ?, number = NULL WHERE number = ?",
                    (session, number),
                )
            else:
                row = None
                db.execute("DELETE FROM helpers WHERE number = ?", (number,))
        if row:
            self.begun(row["machine"], row["provider"], session, row["task"])

    def told(self) -> list[Helper]:
        """The latest first."""
        with self._open() as db:
            rows = db.execute("SELECT * FROM helpers ORDER BY id DESC").fetchall()
        fields = Helper.model_fields.keys() - {"is_automatic"}
        return [Helper(**{name: row[name] for name in fields}) for row in rows]

    @contextmanager
    def _open(self) -> Iterator[sqlite3.Connection]:
        connection = sqlite3.connect(self._path, timeout=30)
        connection.row_factory = sqlite3.Row
        try:
            with connection:
                yield connection
        finally:
            connection.close()


def now() -> str:
    return dt.datetime.now(dt.UTC).isoformat(timespec="milliseconds")
