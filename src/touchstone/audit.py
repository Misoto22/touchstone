"""The log of who was allowed or refused what. Entries are only ever added.

Each entry carries a digest of itself and the one before, and the database
refuses to change or delete any. That shows tampering with single entries. It
is no protection against somebody who owns the machine and rewrites the file.
"""

import datetime as dt
import hashlib
import json
import sqlite3
from collections.abc import Iterator
from contextlib import contextmanager
from pathlib import Path

from touchstone.permissions import Actor

_SCHEMA = """
CREATE TABLE IF NOT EXISTS audit (
    id INTEGER PRIMARY KEY, at TEXT NOT NULL, channel TEXT NOT NULL, actor TEXT NOT NULL,
    action TEXT NOT NULL, target TEXT NOT NULL, allowed INTEGER NOT NULL,
    reason TEXT NOT NULL, digest TEXT NOT NULL
);
CREATE TRIGGER IF NOT EXISTS audit_is_kept BEFORE DELETE ON audit
BEGIN SELECT RAISE(ABORT, 'audit entries are never deleted'); END;
CREATE TRIGGER IF NOT EXISTS audit_is_fixed BEFORE UPDATE ON audit
BEGIN SELECT RAISE(ABORT, 'audit entries are never changed'); END;
"""
_FIELDS = "at, channel, actor, action, target, allowed, reason"


class Audit:
    def __init__(self, path: Path) -> None:
        path.parent.mkdir(parents=True, exist_ok=True)
        self._path = path

    def record(
        self, actor: Actor, action: str, target: str = "", *, allowed: bool = True, reason: str = ""
    ) -> None:
        now = dt.datetime.now(dt.UTC).isoformat(timespec="milliseconds")
        entry = (now, actor.channel, actor.name, action, target, int(allowed), reason)
        with self._open() as connection:
            # Taken before reading, or two writers would build on the same entry.
            connection.execute("BEGIN IMMEDIATE")
            row = connection.execute("SELECT digest FROM audit ORDER BY id DESC LIMIT 1").fetchone()
            connection.execute(
                f"INSERT INTO audit ({_FIELDS}, digest) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                (*entry, _digest(row[0] if row else "", entry)),
            )

    def entries(self, limit: int = 50, *, refused: bool = False) -> list[sqlite3.Row]:
        """The latest entries, oldest of them first."""
        only = "WHERE allowed = 0" if refused else ""
        with self._open() as connection:
            connection.row_factory = sqlite3.Row
            return connection.execute(
                f"SELECT * FROM audit {only} ORDER BY id DESC LIMIT ?", (limit,)
            ).fetchall()[::-1]

    def latest(self, action: str) -> str | None:
        """What the last entry of this kind was about."""
        with self._open() as connection:
            row = connection.execute(
                "SELECT target FROM audit WHERE action = ? ORDER BY id DESC LIMIT 1", (action,)
            ).fetchone()
        return row[0] if row else None

    def broken(self) -> int | None:
        """The first entry that is not as it was written, or nothing."""
        before, expected = "", 1
        with self._open() as connection:
            for row in connection.execute(f"SELECT id, {_FIELDS}, digest FROM audit ORDER BY id"):
                if row[0] != expected or row[-1] != _digest(before, row[1:-1]):
                    return expected
                before, expected = row[-1], expected + 1
        return None

    @contextmanager
    def _open(self) -> Iterator[sqlite3.Connection]:
        connection = sqlite3.connect(self._path, timeout=30)
        try:
            connection.executescript(_SCHEMA)
            with connection:
                yield connection
        finally:
            connection.close()


def _digest(before: str, entry: tuple[object, ...]) -> str:
    return hashlib.sha256(json.dumps([before, *entry]).encode()).hexdigest()
