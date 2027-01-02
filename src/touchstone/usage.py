"""How many tokens each model used on each machine, and what they would cost at its API.

Claude Code and Codex keep a record of every session, which `usage_log` reads. Another
machine is sent that file and reads its own records, so that only numbers come from there.
"""

import datetime as dt
import json
import sqlite3
import threading
import time
from collections.abc import Callable, Iterator, Mapping
from contextlib import closing, contextmanager
from dataclasses import astuple
from importlib.resources import files
from pathlib import Path
from typing import Any

from touchstone import usage_log
from touchstone.command import environment, follow
from touchstone.engines import event
from touchstone.machine import states_directory
from touchstone.prices import Tokens, as_of, cost

#: Days back in which a file must have changed to be read, and seconds between two passes.
_BACK, _REST = 35, 120
#: How long is rested for each second of work.
_EASE = 0.5
#: Seconds between two questions to another machine, and how long it may take to answer.
#: What it has said until then is kept, and the next answer goes on from there.
_APART, _PATIENCE = 600, 600
#: The program that reads the records, for a shell that was not started by a person. It is
#: said when there is none, since not every machine hands on how a command ended.
_MISSING = "touchstone: missing"
_PYTHON = (
    'PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"; '
    f"command -v python3 >/dev/null || {{ echo '{_MISSING}'; exit; }}; exec python3 -"
)
#: `machine` is empty for the one this runs on, whatever its owner calls it.
_TABLES = """
CREATE TABLE IF NOT EXISTS used (
    id TEXT PRIMARY KEY, at REAL NOT NULL, provider TEXT NOT NULL, model TEXT NOT NULL,
    effort TEXT NOT NULL, project TEXT NOT NULL,
    fresh INTEGER NOT NULL, cached INTEGER NOT NULL, written INTEGER NOT NULL,
    kept INTEGER NOT NULL, out INTEGER NOT NULL, machine TEXT NOT NULL DEFAULT ''
) WITHOUT ROWID;
CREATE INDEX IF NOT EXISTS used_at ON used (at);
CREATE TABLE IF NOT EXISTS files (
    path TEXT PRIMARY KEY, done INTEGER NOT NULL,
    model TEXT NOT NULL DEFAULT '', effort TEXT NOT NULL DEFAULT '',
    project TEXT NOT NULL DEFAULT ''
) WITHOUT ROWID;
"""
#: A copy of a message counts once, and a later line of it knows more than an earlier one.
_KEEP = """
INSERT INTO used VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT (id) DO UPDATE SET
    fresh = excluded.fresh, cached = excluded.cached, written = excluded.written,
    kept = excluded.kept, out = excluded.out
WHERE excluded.out >= used.out
"""


class Usage:
    """`claude_homes` are the folders of all Claude accounts that are used here.

    Without them it is the folder that the program uses by itself, as for Codex.
    `here` is what this machine is called, and `others` how each other one runs a command.
    """

    def __init__(
        self,
        path: Path | None = None,
        claude_homes: tuple[Path, ...] = (),
        codex_home: Path | None = None,
        *,
        here: str = "here",
        others: Mapping[str, Callable[[str], list[str]]] | None = None,
    ) -> None:
        self._path = path or states_directory() / "usage.sqlite"
        self._claude = claude_homes or (Path.home() / ".claude",)
        self._codex = codex_home or Path.home() / ".codex"
        self._here = here
        self._others = dict(others or {})
        self._asked = {id_: {"problem": "", "read": None} for id_ in (here, *self._others)}
        self._is_reading = False
        self._is_known = False
        self._lock = threading.Lock()
        self._path.parent.mkdir(parents=True, exist_ok=True)
        with self._open() as connection:
            connection.execute("PRAGMA journal_mode = WAL")
            connection.executescript(_TABLES)
            columns = {row[1] for row in connection.execute("PRAGMA table_info(used)")}
            if "machine" not in columns:
                connection.execute("ALTER TABLE used ADD COLUMN machine TEXT NOT NULL DEFAULT ''")

    def begin(self) -> None:
        threading.Thread(target=self._keep_reading, daemon=True, name="usage").start()
        for id_ in self._others:
            threading.Thread(
                target=self._keep_asking, args=(id_,), daemon=True, name=f"usage {id_}"
            ).start()

    def refresh(self, patience: float = float("inf"), ease: float = 0) -> bool:
        """Read what is new, the latest sessions first. Whether all of it was read in time.

        `ease` is how many seconds are rested for each second of work.
        """
        end = time.monotonic() + patience
        with self._lock:
            self._is_reading = not self._is_known
            try:
                with self._open() as connection:
                    read = dict(connection.execute("SELECT path, done FROM files").fetchall())
                for path, kind in usage_log.found(self._claude, self._codex, _BACK):
                    if _size(path) == read.get(str(path)):
                        continue
                    while not self._read(path, kind, ease):
                        if time.monotonic() > end:
                            return False
                    if time.monotonic() > end:
                        return False
                self._is_known = True
                self._note(self._here)
                return True
            finally:
                self._is_reading = False

    def ask(self, id_: str) -> bool:
        """Let another machine tell what is new there. Whether it told all of it."""
        mark, is_whole, is_missing = f"{id_}:", False, False
        with self._open() as connection:
            known = {
                path.removeprefix(mark): (done, context)
                for path, done, *context in connection.execute(
                    "SELECT path, done, model, effort, project FROM files WHERE path GLOB ?",
                    (f"{mark}*",),
                )
            }

        def line(text: str) -> bool:
            nonlocal is_whole, is_missing
            is_whole, is_missing = text.strip() == "end", text.strip() == _MISSING
            told = event(text)
            if told:
                with self._open() as connection:
                    _keep(connection, mark + told["path"], told["done"], told["context"])
                    connection.executemany(_KEEP, [(*row, id_) for row in told["rows"]])
            return not is_whole

        script = files("touchstone").joinpath("usage_log.py").read_text(encoding="utf-8")
        asked = json.dumps({"days": _BACK, "known": known})
        result = follow(
            self._others[id_](_PYTHON),
            line,
            cwd=Path.home(),
            timeout=_PATIENCE,
            env=environment("SSH_AUTH_SOCK"),
            stdin=f"{script}\n\ntell(json.loads({asked!r}))\n",
        )
        if is_whole:
            self._note(id_)
        elif result.timed_out:
            self._note(id_, "it took too long to answer, and is asked for the rest later")
        elif is_missing:
            self._note(id_, "it has no Python, which reads the records there")
        else:
            self._note(id_, "it does not answer")
        return is_whole

    def _note(self, id_: str, problem: str = "") -> None:
        now = dt.datetime.now(dt.UTC).isoformat(timespec="milliseconds")
        read = self._asked[id_]["read"] if problem else now
        self._asked[id_] = {"problem": problem, "read": read}

    def add(
        self, provider: str, model: str, project: str, tokens: Tokens, at: dt.datetime, id: str
    ) -> None:
        """Count a session of a program that keeps no record which could be read here."""
        about = (f"{provider} {id}", at.timestamp(), provider, model, "", project)
        with self._open() as connection:
            connection.execute(_KEEP, (*about, *astuple(tokens), ""))

    def told(self, days: int) -> dict[str, Any]:
        """The use of today and the days before it, `days` in all, by the clock of this machine."""
        first = dt.datetime.now().astimezone().date() - dt.timedelta(days=max(1, days) - 1)
        start = dt.datetime.combine(first, dt.time()).timestamp()
        with self._open() as connection:
            connection.row_factory = sqlite3.Row
            rows = connection.execute(
                "SELECT date(at, 'unixepoch', 'localtime') AS day, machine, provider, model,"
                " project,"
                " count(*) AS messages, sum(fresh) AS fresh, sum(cached) AS cached,"
                " sum(written) AS written, sum(kept) AS kept, sum(out) AS out"
                " FROM used WHERE at >= ? GROUP BY 1, 2, 3, 4, 5 ORDER BY 1, 2, 3, 4, 5",
                (start,),
            ).fetchall()
            efforts = connection.execute(
                "SELECT machine, provider, model, effort, sum(out) AS out, count(*) AS messages"
                " FROM used WHERE at >= ? GROUP BY 1, 2, 3, 4 ORDER BY 1, 2, 3, 5 DESC",
                (start,),
            ).fetchall()
            since = connection.execute(
                "SELECT date(min(at), 'unixepoch', 'localtime') FROM used"
            ).fetchone()[0]
        return {
            "days": days,
            "as_of": as_of(),
            "is_reading": self._is_reading,
            "since": since,
            "machines": [{"machine": id_} | each for id_, each in self._asked.items()],
            "rows": [self._placed(_priced(row)) for row in rows],
            "efforts": [self._placed(dict(row)) for row in efforts],
        }

    def _keep_reading(self) -> None:
        while True:
            self.refresh(ease=_EASE)
            time.sleep(_REST)

    def _keep_asking(self, id_: str) -> None:
        while True:
            self.ask(id_)
            time.sleep(_APART)

    def _placed(self, told: dict[str, Any]) -> dict[str, Any]:
        return told | {"machine": told["machine"] or self._here}

    def _read(self, path: Path, kind: str, ease: float) -> bool:
        """Take in the next piece of a record. Whether that was its last."""
        begun = time.monotonic()
        with self._open() as connection:
            known = connection.execute(
                "SELECT done, model, effort, project FROM files WHERE path = ?", (str(path),)
            ).fetchone()
            done, *context = known or (0, "", "", "")
            new = usage_log.piece(path, kind, done, context)
            if not new:
                return True
            rows, done, context, has_more = new
            connection.executemany(_KEEP, [(*row, "") for row in rows])
            _keep(connection, str(path), done, context)
        time.sleep(ease * (time.monotonic() - begun))
        return not has_more

    @contextmanager
    def _open(self) -> Iterator[sqlite3.Connection]:
        with closing(sqlite3.connect(self._path, timeout=30)) as connection, connection:
            yield connection


def _size(path: Path) -> int:
    try:
        return path.stat().st_size
    except OSError:
        return -1


def _keep(connection: sqlite3.Connection, path: str, done: int, context: list[str]) -> None:
    """Remember how far a record was read."""
    connection.execute(
        "INSERT OR REPLACE INTO files VALUES (?, ?, ?, ?, ?)", (path, done, *context)
    )


def _priced(row: sqlite3.Row) -> dict[str, Any]:
    told = dict(row)
    kept = told.pop("kept")
    used = Tokens(told["fresh"], told["cached"], told["written"], kept, told["out"])
    return told | {"written": told["written"] + kept, "cost": cost(told["model"], used)}
