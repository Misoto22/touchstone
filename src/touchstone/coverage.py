"""Which files each loop has searched, and in which version.

Without it every run begins at the same striking places. A file counts as
searched once a session has read all of it and named no suspicion there that
is still unexamined. A later version of the file is unsearched again.
"""

import sqlite3
from collections.abc import Iterable, Mapping
from contextlib import closing
from dataclasses import dataclass
from pathlib import Path

from touchstone.permissions import FileRules, matches
from touchstone.records import Call
from touchstone.workspace import under

_SCHEMA = """
CREATE TABLE IF NOT EXISTS coverage (
    loop TEXT NOT NULL, path TEXT NOT NULL, blob TEXT NOT NULL,
    searched REAL, offered INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (loop, path)
);
"""
#: Files that hold no behaviour, unless a loop names its own `paths`.
_QUIET = (
    "*.css", "*.csv", "*.gif", "*.ico", "*.jpeg", "*.jpg", "*.json", "*.lock", "*.md", "*.mp4",
    "*.pdf", "*.png", "*.rst", "*.snap", "*.svg", "*.ttf", "*.txt", "*.webp", "*.woff", "*.woff2",
    ".*", "LICENSE*",
)  # fmt: skip


@dataclass(frozen=True, slots=True)
class Standing:
    """How far one loop has got with the files as they are now."""

    searched: int
    #: Unsearched files, where to begin first.
    left: tuple[str, ...]
    #: Searched files, the longest ago first.
    done: tuple[str, ...]


class Coverage:
    def __init__(self, path: Path) -> None:
        self._path = path

    def standing(self, loop: str, files: Mapping[str, str], recent: Iterable[str]) -> Standing:
        """`files` maps each path to its version; `recent` is what changed last, first."""
        with closing(self._open()) as connection:
            rows = connection.execute(
                "SELECT path, blob, searched, offered FROM coverage WHERE loop = ?", (loop,)
            ).fetchall()
        # What is known about an earlier version says nothing about this one.
        known = {path: (at, count) for path, blob, at, count in rows if files.get(path) == blob}
        age = {path: place for place, path in enumerate(recent)}

        def turn(path: str) -> tuple[int, int, str]:
            # A file that sessions were shown and passed over goes behind the
            # others, or it would stay in front for good.
            return known.get(path, (None, 0))[1], age.get(path, len(age)), path

        done = {path: at for path, (at, _) in known.items() if at is not None}
        left = sorted((path for path in files if path not in done), key=turn)
        return Standing(len(done), tuple(left), tuple(sorted(done, key=lambda path: done[path])))

    def offer(self, loop: str, files: Mapping[str, str]) -> None:
        """Remember that a session was shown these files as places to begin."""
        self._put(
            "INSERT INTO coverage (loop, path, blob, offered) VALUES (?, ?, ?, 1)"
            " ON CONFLICT (loop, path) DO UPDATE SET searched = NULL,"
            " offered = CASE WHEN blob = excluded.blob THEN offered + 1 ELSE 1 END,"
            " blob = excluded.blob",
            [(loop, path, blob) for path, blob in files.items()],
        )

    def search(self, loop: str, files: Mapping[str, str], now: float) -> None:
        """Remember that these versions were searched."""
        self._put(
            "INSERT INTO coverage (loop, path, blob, searched) VALUES (?, ?, ?, ?)"
            " ON CONFLICT (loop, path) DO UPDATE SET searched = excluded.searched,"
            " offered = 0, blob = excluded.blob",
            [(loop, path, blob, now) for path, blob in files.items()],
        )

    def _put(self, statement: str, rows: list[tuple[object, ...]]) -> None:
        with closing(self._open()) as connection, connection:
            connection.executemany(statement, rows)

    def _open(self) -> sqlite3.Connection:
        connection = sqlite3.connect(self._path, timeout=30)
        connection.executescript(_SCHEMA)
        return connection


def relevant(
    files: Mapping[str, str], patterns: tuple[str, ...], tests: tuple[str, ...], rules: FileRules
) -> dict[str, str]:
    """The files a loop has to get through."""

    def counts(path: str) -> bool:
        if rules.why_not_read(path):
            return False
        if patterns:
            return matches(path, patterns)
        return not under(path, tests) and not matches(path, _QUIET)

    return {path: blob for path, blob in files.items() if counts(path)}


def read_whole(calls: Iterable[Call]) -> set[str]:
    """The files of which a session saw every line, in however many parts."""
    seen: dict[str, set[int]] = {}
    length: dict[str, int] = {}
    for call in calls:
        if call.ok and call.lines is not None:
            first, last, total = call.lines
            seen.setdefault(call.target, set()).update(range(first, last + 1))
            length[call.target] = total
    return {path for path, lines in seen.items() if len(lines) >= length[path]}
