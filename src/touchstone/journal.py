"""The record of every run, step, tool call and finding, in one SQLite file."""

import datetime as dt
import json
import os
import secrets
import sqlite3
import statistics
from collections.abc import Iterator, Mapping
from contextlib import contextmanager
from dataclasses import dataclass
from pathlib import Path

from touchstone.memory import Passage
from touchstone.records import Call, Finding, Task

_SCHEMA = """
CREATE TABLE IF NOT EXISTS runs (
    id TEXT PRIMARY KEY, loop TEXT NOT NULL, started TEXT NOT NULL,
    finished TEXT, outcome TEXT, detail TEXT,
    follows INTEGER, pull INTEGER
);
CREATE TABLE IF NOT EXISTS steps (
    id INTEGER PRIMARY KEY, run TEXT NOT NULL REFERENCES runs(id), name TEXT NOT NULL,
    started TEXT NOT NULL, seconds REAL NOT NULL, result TEXT NOT NULL, detail TEXT NOT NULL,
    model TEXT, brief TEXT, cost REAL, tokens_in INTEGER, tokens_out INTEGER
);
CREATE TABLE IF NOT EXISTS calls (
    step INTEGER NOT NULL REFERENCES steps(id), tool TEXT NOT NULL, target TEXT NOT NULL,
    started REAL NOT NULL, seconds REAL NOT NULL, refusal TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS findings (
    id TEXT PRIMARY KEY, run TEXT, title TEXT NOT NULL, summary TEXT NOT NULL,
    paths TEXT NOT NULL, state TEXT NOT NULL, reason TEXT NOT NULL,
    pull INTEGER, loop TEXT NOT NULL, created TEXT NOT NULL, updated TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS live (
    run TEXT PRIMARY KEY REFERENCES runs(id), process INTEGER NOT NULL,
    step TEXT NOT NULL, started TEXT NOT NULL,
    calls INTEGER NOT NULL DEFAULT 0, tool TEXT NOT NULL DEFAULT '',
    target TEXT NOT NULL DEFAULT ''
);
CREATE TABLE IF NOT EXISTS tasks (
    id TEXT PRIMARY KEY, loop TEXT NOT NULL, text TEXT NOT NULL,
    by TEXT NOT NULL, created TEXT NOT NULL, run TEXT
);
CREATE TABLE IF NOT EXISTS subjects (
    loop TEXT NOT NULL, id TEXT NOT NULL, title TEXT NOT NULL DEFAULT '',
    focus TEXT NOT NULL DEFAULT '', is_on INTEGER NOT NULL DEFAULT 1,
    begun TEXT NOT NULL DEFAULT '', PRIMARY KEY (loop, id)
);
CREATE TABLE IF NOT EXISTS allowance (
    period TEXT PRIMARY KEY, used REAL NOT NULL, seen TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS steps_of_run ON steps (run);
CREATE INDEX IF NOT EXISTS calls_of_step ON calls (step);
"""

#: States in which a pull request still holds its files.
OPEN = ("proposed", "waiting")
#: Outcomes that leave nothing wrong. Everything else needs a look.
FINE = (
    "clean",
    "kept",
    "proposed",
    "waiting",
    "rehearsed",
    "duplicate",
    "refuted",
    "closed",
    "full",
    "broken",
    "paused",
)
#: How many earlier runs say how long a step usually takes.
_USUAL = 20


@dataclass(frozen=True, slots=True)
class Known:
    """An earlier finding, and what became of it."""

    id: str
    title: str
    summary: str
    state: str
    reason: str
    paths: tuple[str, ...]
    pull: int | None
    loop: str = ""
    #: When that was last heard of.
    updated: str = ""

    @property
    def passage(self) -> Passage:
        files = ", ".join(self.paths)
        return Passage(
            "finding", self.title, f"{self.state}: {self.reason}\n{self.summary}\n{files}"
        )


@dataclass(frozen=True, slots=True)
class Step:
    """What one step did, for the record."""

    name: str
    result: str
    detail: str = ""
    model: str | None = None
    #: A digest of the instructions a model was given. Only model steps have one.
    brief: str | None = None
    cost: float | None = None
    tokens_in: int | None = None
    tokens_out: int | None = None
    calls: tuple[Call, ...] = ()


@dataclass(frozen=True, slots=True)
class KeptSubject:
    """What the owner chose about a subject of a loop, and when a run last took it up."""

    title: str
    #: Only of one that the owner wrote.
    focus: str
    is_on: bool
    begun: str


class Journal:
    def __init__(self, path: Path) -> None:
        path.parent.mkdir(parents=True, exist_ok=True)
        self.path = path
        with self._open() as connection:
            connection.executescript(_SCHEMA)

    def start(self, run: str, loop: str, follows: int | None = None) -> None:
        """`follows` is the pull request that the run takes up again."""
        with self._open() as connection:
            _start(connection, run, loop, follows)

    def queue(self, loop: str, text: str, by: str) -> Task:
        """Set a task for whoever takes the next one."""
        task = Task(id=secrets.token_hex(6), loop=loop, text=text, by=by, created=_now())
        with self._open() as connection:
            connection.execute(
                "INSERT INTO tasks (id, loop, text, by, created) VALUES (?, ?, ?, ?, ?)",
                (task.id, task.loop, task.text, task.by, task.created),
            )
        return task

    def queued(self) -> tuple[Task, ...]:
        """The tasks nobody has taken up, the oldest first."""
        with self._open() as connection:
            rows = connection.execute(
                "SELECT id, loop, text, by, created FROM tasks WHERE run IS NULL ORDER BY rowid"
            ).fetchall()
        return tuple(
            Task(id=row[0], loop=row[1], text=row[2], by=row[3], created=row[4]) for row in rows
        )

    def take(self, task: str, run: str) -> bool:
        """Start a run with a task. False: it was withdrawn or taken a moment ago."""
        with self._open() as connection:
            taken = connection.execute(
                "UPDATE tasks SET run = ? WHERE id = ? AND run IS NULL RETURNING loop", (run, task)
            ).fetchall()
            # Both or neither, so that a task is always either queued or a run.
            for row in taken:
                _start(connection, run, row[0], None)
        return bool(taken)

    def withdraw(self, task: str) -> bool:
        """Drop a task that no run has taken up yet."""
        with self._open() as connection:
            return bool(
                connection.execute(
                    "DELETE FROM tasks WHERE id = ? AND run IS NULL", (task,)
                ).rowcount
            )

    def subjects(self, loop: str) -> dict[str, KeptSubject]:
        """Those with something to remember, in the order they came."""
        with self._open() as connection:
            rows = connection.execute(
                "SELECT id, title, focus, is_on, begun FROM subjects WHERE loop = ? ORDER BY rowid",
                (loop,),
            ).fetchall()
        return {row[0]: KeptSubject(row[1], row[2], bool(row[3]), row[4]) for row in rows}

    def switch(self, loop: str, subject: str, *, is_on: bool) -> None:
        with self._open() as connection:
            connection.execute(
                "INSERT INTO subjects (loop, id, is_on) VALUES (?, ?, ?)"
                " ON CONFLICT (loop, id) DO UPDATE SET is_on = excluded.is_on",
                (loop, subject, is_on),
            )

    def begin_subject(self, loop: str, subject: str) -> None:
        with self._open() as connection:
            connection.execute(
                "INSERT INTO subjects (loop, id, begun) VALUES (?, ?, ?)"
                " ON CONFLICT (loop, id) DO UPDATE SET begun = excluded.begun",
                (loop, subject, _now()),
            )

    def add_subject(self, loop: str, subject: str, title: str, focus: str) -> None:
        with self._open() as connection:
            connection.execute(
                "INSERT INTO subjects (loop, id, title, focus) VALUES (?, ?, ?, ?)",
                (loop, subject, title, focus),
            )

    def remove_subject(self, loop: str, subject: str) -> bool:
        """Only one that the owner wrote."""
        with self._open() as connection:
            return bool(
                connection.execute(
                    "DELETE FROM subjects WHERE loop = ? AND id = ? AND focus != ''",
                    (loop, subject),
                ).rowcount
            )

    def supersede(self, run: str) -> tuple[str, ...]:
        """End the runs that wait for a decision about a pull request `run` has changed."""
        with self._open() as connection:
            rows = connection.execute(
                "UPDATE runs SET outcome = 'superseded', detail = 'run ' || ?1 || ' went on'"
                " WHERE outcome = 'waiting' AND id != ?1"
                " AND pull = (SELECT pull FROM runs WHERE id = ?1) RETURNING id",
                (run,),
            ).fetchall()
        return tuple(row[0] for row in rows)

    def finish(self, run: str, outcome: str, detail: str) -> None:
        with self._open() as connection:
            connection.execute(
                "UPDATE runs SET finished = ?, outcome = ?, detail = ? WHERE id = ?",
                (_now(), outcome, detail, run),
            )
            connection.execute("DELETE FROM live WHERE run = ?", (run,))

    def begin(self, run: str, step: str) -> None:
        """Note which step a run is in, for whoever watches it."""
        with self._open() as connection:
            _begin(connection, run, step)

    def using(self, run: str, tool: str, target: str) -> None:
        """Note which tool the model of the current step has just taken up."""
        with self._open() as connection:
            connection.execute(
                "UPDATE live SET calls = calls + 1, tool = ?, target = ? WHERE run = ?",
                (tool, target, run),
            )

    def live(self) -> dict[str, sqlite3.Row]:
        """What the runs that still go on are doing. One whose process is gone does not."""
        with self._open() as connection:
            connection.row_factory = sqlite3.Row
            rows = connection.execute("SELECT * FROM live").fetchall()
        return {row["run"]: row for row in rows if _exists(row["process"])}

    def usual(self, loop: str) -> dict[str, float]:
        """The seconds each step of a loop has usually taken lately."""
        with self._open() as connection:
            rows = connection.execute(
                "SELECT name, seconds FROM (SELECT name, seconds, ROW_NUMBER() OVER"
                " (PARTITION BY name ORDER BY steps.id DESC) AS place"
                " FROM steps JOIN runs ON runs.id = steps.run WHERE loop = ?) WHERE place <= ?",
                (loop, _USUAL),
            ).fetchall()
        taken: dict[str, list[float]] = {}
        for name, seconds in rows:
            taken.setdefault(name, []).append(seconds)
        return {name: statistics.median(each) for name, each in taken.items()}

    def note_allowance(self, used: Mapping[str, float]) -> None:
        """Keep how much of each subscription window was used when a session last heard."""
        with self._open() as connection:
            connection.executemany(
                "INSERT OR REPLACE INTO allowance VALUES (?, ?, ?)",
                [(period, share, _now()) for period, share in used.items()],
            )

    def allowance(self) -> list[sqlite3.Row]:
        with self._open() as connection:
            connection.row_factory = sqlite3.Row
            return connection.execute("SELECT * FROM allowance ORDER BY period").fetchall()

    def outcome(self, run: str) -> tuple[str | None] | None:
        """How a run ended, `(None,)` while it has not, or nothing for an unknown run."""
        with self._open() as connection:
            row = connection.execute("SELECT outcome FROM runs WHERE id = ?", (run,)).fetchone()
        return tuple(row) if row else None

    def oldest(self, outcome: str) -> str | None:
        """The run that has stood at this outcome the longest."""
        with self._open() as connection:
            row = connection.execute(
                "SELECT id FROM runs WHERE outcome = ? ORDER BY started, rowid LIMIT 1", (outcome,)
            ).fetchone()
        return row[0] if row else None

    def paused(self) -> str | None:
        """The latest run that stopped at a usage limit and can go on."""
        with self._open() as connection:
            row = connection.execute(
                "SELECT id FROM runs WHERE outcome = 'paused' ORDER BY started DESC LIMIT 1"
            ).fetchone()
        return row[0] if row else None

    def interrupted(self) -> str | None:
        """The oldest run whose process ended without a word. Only while no run is going on."""
        with self._open() as connection:
            row = connection.execute(
                "SELECT id FROM runs WHERE outcome IS NULL ORDER BY started, rowid LIMIT 1"
            ).fetchone()
        return row[0] if row else None

    def give_back(self, run: str) -> None:
        """Queue the task of a run again, if it had one."""
        with self._open() as connection:
            connection.execute("UPDATE tasks SET run = NULL WHERE run = ?", (run,))

    def step(self, run: str, step: Step, seconds: float) -> None:
        with self._open() as connection:
            cursor = connection.execute(
                "INSERT INTO steps (run, name, started, seconds, result, detail,"
                " model, brief, cost, tokens_in, tokens_out)"
                " VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                (
                    run,
                    step.name,
                    _now(ago=seconds),
                    round(seconds, 3),
                    step.result,
                    step.detail,
                    step.model,
                    step.brief,
                    step.cost,
                    step.tokens_in,
                    step.tokens_out,
                ),
            )
            connection.executemany(
                "INSERT INTO calls VALUES (?, ?, ?, ?, ?, ?)",
                [
                    (cursor.lastrowid, c.tool, c.target, c.started, c.seconds, c.refusal)
                    for c in step.calls
                ],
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
            connection.execute("UPDATE runs SET pull = ? WHERE id = ?", (pull, run))
            row = connection.execute("SELECT loop FROM runs WHERE id = ?", (run,)).fetchone()
        loop = row[0] if row else ""
        known = Known(finding.id, finding.title, finding.summary, state, reason, paths, pull, loop)
        self._put(run, known)

    def adopt(self, known: Known) -> None:
        """Take over a finding as GitHub tells it, from this machine or another."""
        self._put(None, known)

    def known(self, since: str = "") -> tuple[Known, ...]:
        """The findings, the latest news first. `since` leaves out those raised before."""
        with self._open() as connection:
            rows = connection.execute(
                "SELECT id, title, summary, state, reason, paths, pull, loop, updated FROM findings"
                " WHERE created >= ? ORDER BY updated DESC, rowid DESC",
                (since,),
            ).fetchall()
        return tuple(Known(*row[:5], tuple(json.loads(row[5])), *row[6:]) for row in rows)

    def runs(self, limit: int = 20) -> list[sqlite3.Row]:
        """The latest runs with their total time, cost and tokens."""
        with self._open() as connection:
            connection.row_factory = sqlite3.Row
            # A total over a step whose cost is unknown would be a wrong total,
            # so it is left empty. Only steps that ran a model carry a brief.
            return connection.execute(
                "SELECT runs.*,"
                " COALESCE((SELECT NULLIF(text, '') FROM tasks WHERE tasks.run = runs.id),"
                " (SELECT title FROM findings WHERE findings.run = runs.id"
                " OR findings.pull = COALESCE(runs.pull, runs.follows) LIMIT 1), '') AS title,"
                " SUM(seconds) AS seconds, SUM(tokens_in) AS tokens_in,"
                " SUM(tokens_out) AS tokens_out,"
                " CASE WHEN SUM(brief IS NOT NULL AND cost IS NULL) THEN NULL"
                " ELSE SUM(cost) END AS cost"
                " FROM runs LEFT JOIN steps ON steps.run = runs.id"
                " GROUP BY runs.id ORDER BY runs.started DESC, runs.rowid DESC LIMIT ?",
                (limit,),
            ).fetchall()

    def spending(self, since: str) -> list[sqlite3.Row]:
        """What each run since then used, and how many of its sessions have no price."""
        with self._open() as connection:
            connection.row_factory = sqlite3.Row
            return connection.execute(
                "SELECT runs.loop, runs.outcome, runs.follows, SUM(cost) AS cost,"
                " COALESCE(SUM(tokens_in), 0) + COALESCE(SUM(tokens_out), 0) AS tokens,"
                " COALESCE(SUM(brief IS NOT NULL AND cost IS NULL), 0) AS unpriced"
                " FROM runs LEFT JOIN steps ON steps.run = runs.id"
                " WHERE runs.started >= ? GROUP BY runs.id",
                (since,),
            ).fetchall()

    def steps(self, *runs: str) -> dict[str, list[sqlite3.Row]]:
        """What each run did, in order, with the number of tool calls and refusals."""
        found: dict[str, list[sqlite3.Row]] = {run: [] for run in runs}
        with self._open() as connection:
            connection.row_factory = sqlite3.Row
            for row in connection.execute(
                "SELECT steps.*, COUNT(calls.tool) AS calls, COALESCE(SUM(calls.refusal != ''), 0)"
                " AS refused FROM steps LEFT JOIN calls ON calls.step = steps.id"
                f" WHERE run IN ({', '.join('?' * len(runs))}) GROUP BY steps.id ORDER BY steps.id",
                runs,
            ):
                found[row["run"]].append(row)
        return found

    def calls(self, step: int) -> list[sqlite3.Row]:
        with self._open() as connection:
            connection.row_factory = sqlite3.Row
            return connection.execute(
                "SELECT * FROM calls WHERE step = ? ORDER BY started", (step,)
            ).fetchall()

    def _put(self, run: str | None, known: Known) -> None:
        with self._open() as connection:
            connection.execute(
                "INSERT INTO findings"
                " (id, run, title, summary, paths, state, reason, pull, loop, created, updated)"
                " VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)"
                " ON CONFLICT(id) DO UPDATE SET run = COALESCE(excluded.run, run),"
                " title = excluded.title, summary = excluded.summary, paths = excluded.paths,"
                " state = excluded.state, reason = excluded.reason, pull = excluded.pull,"
                " updated = excluded.updated",
                (
                    known.id,
                    run,
                    known.title,
                    known.summary,
                    json.dumps(known.paths),
                    known.state,
                    known.reason,
                    known.pull,
                    known.loop,
                    _now(),
                    _now(),
                ),
            )

    @contextmanager
    def _open(self) -> Iterator[sqlite3.Connection]:
        connection = sqlite3.connect(self.path, timeout=30)
        try:
            with connection:
                yield connection
        finally:
            connection.close()


def _start(connection: sqlite3.Connection, run: str, loop: str, follows: int | None) -> None:
    connection.execute(
        "INSERT INTO runs (id, loop, started, follows) VALUES (?, ?, ?, ?)",
        (run, loop, _now(), follows),
    )
    # It goes on from now, before it has reached its first step.
    _begin(connection, run, "")


def _begin(connection: sqlite3.Connection, run: str, step: str) -> None:
    connection.execute(
        "INSERT OR REPLACE INTO live (run, process, step, started) VALUES (?, ?, ?, ?)",
        (run, os.getpid(), step, _now()),
    )


def _now(*, ago: float = 0) -> str:
    then = dt.datetime.now(dt.UTC) - dt.timedelta(seconds=ago)
    return then.isoformat(timespec="milliseconds")


def _exists(process: int) -> bool:
    try:
        os.kill(process, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        return True
    return True
