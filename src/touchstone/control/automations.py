"""Prompts that begin a session by themselves, at the times their owner chose.

A time is claimed on disk before anything is done for it, so it is never begun twice, and what is
claimed goes through the outbox like all that is said to sessions: a machine that is away or has
enough to do is waited for. Whatever happened is kept as a run, for its owner to see.
"""

import datetime as dt
import secrets
import sqlite3
import threading
import time
import traceback
from collections.abc import Callable, Iterator
from contextlib import contextmanager
from itertools import pairwise
from pathlib import Path
from typing import Annotated, Any, Literal

from pydantic import StringConstraints, model_validator

from touchstone import choices
from touchstone.config import ConfigError
from touchstone.control import schedule
from touchstone.control.helpers import Helper
from touchstone.control.outbox import Outbox
from touchstone.control.schedule import When
from touchstone.control.sessions import Begin, Busy, Sessions, Silent
from touchstone.records import Record

_SCHEMA = """
CREATE TABLE IF NOT EXISTS automations (
    id TEXT PRIMARY KEY, made_at TEXT NOT NULL, is_on INTEGER NOT NULL, since TEXT NOT NULL,
    wanted TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS runs (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    automation TEXT NOT NULL REFERENCES automations (id) ON DELETE CASCADE,
    at TEXT NOT NULL, due TEXT, state TEXT NOT NULL, machine TEXT NOT NULL,
    provider TEXT NOT NULL DEFAULT '', session TEXT NOT NULL DEFAULT '', number INTEGER,
    problem TEXT NOT NULL DEFAULT '', times INTEGER NOT NULL DEFAULT 1,
    cause INTEGER NOT NULL DEFAULT 0, workflow TEXT NOT NULL DEFAULT '',
    UNIQUE (automation, due)
);
"""
#: A time that was missed longer ago than this is only noted.
_LATE = dt.timedelta(days=1)
#: Seconds between two looks at the clock. A Mac that sleeps does not count them, so nobody can
#: simply wait until the next time.
_EVERY = 15
#: Seconds that a condition may take, and until a machine that did not answer is asked again.
_PATIENCE, _AGAIN = 120, 60
#: Automations at most, and runs of each that are kept.
_MOST, _KEPT = 100, 20
#: What a shell says of a command that is not there or cannot be run.
_BROKEN = (126, 127)
#: How often a workflow is tried to be mended until it has gone well once.
_TRIES = 2
#: Nothing came of these, and a row of them is told as one.
_QUIET = ("nothing", "skipped", "missed")

State = Literal[
    #: Asked whether there is something to do, then handed over, and kept until the machine can.
    "checking",
    "handing",
    "waiting",
    "begun",
    #: The condition did not hold, or the session before still works, or nobody was there in time.
    "nothing",
    "skipped",
    "missed",
    "failed",
    #: Nobody knows whether it arrived.
    "unsure",
    "withdrawn",
]


class Failure(Record):
    """A run that went wrong, as the automations need to know it."""

    repository: str
    run: int
    workflow: str
    ended: str
    #: When this workflow last went well. Empty: not as far back as is known.
    passed: str = ""
    #: Why no agent can help, such as a bill that only its owner can pay.
    hopeless: str = ""


class Wanted(Record):
    """What the app sends."""

    name: Annotated[str, StringConstraints(max_length=80, strip_whitespace=True)] = ""
    when: When
    machine: Annotated[str, StringConstraints(min_length=1, max_length=60)]
    #: The session as it is begun each time.
    wish: Begin
    #: A command that has to succeed in the folder of the project first. Empty: always.
    condition: Annotated[str, StringConstraints(max_length=1_000, strip_whitespace=True)] = ""

    @model_validator(mode="after")
    def _can_be_repeated(self) -> Wanted:
        wish = self.wish
        if wish.files or wish.after or wish.copied or not wish.text.strip():
            raise ValueError("only words can be said again and again")
        if not wish.folder and not wish.repository:
            raise ValueError("it has to work somewhere")
        if self.when.kind == "failure" and not (wish.repository and wish.apart):
            raise ValueError("what fails is mended on a branch of its own")
        return self

    def called(self) -> str:
        return self.name or self.wish.text.strip().splitlines()[0][:60]


class Run(Record):
    id: int
    at: str
    #: When it should have been. Nothing where its owner tapped.
    due: str | None
    state: State
    machine: str
    provider: str
    #: Empty until it is begun.
    session: str
    problem: str
    #: How often in a row it was like this.
    times: int
    #: The run on GitHub that failed, where that began it, and its workflow.
    cause: int
    workflow: str


class Automation(Record):
    id: str
    name: str
    is_on: bool
    when: When
    #: Nothing where it is off.
    next: str | None
    machine: str
    wish: dict[str, Any]
    condition: str
    #: The latest first.
    runs: tuple[Run, ...]


class Automations:
    def __init__(
        self,
        path: Path,
        sessions: Sessions,
        outbox: Outbox,
        note: Callable[[str, str, str], None],
        now: Callable[[], dt.datetime] = lambda: dt.datetime.now(dt.UTC),
        zone: Callable[[], dt.tzinfo] = schedule.here,
    ) -> None:
        self._path, self._sessions, self._outbox, self._note = path, sessions, outbox, note
        self._now, self._zone = now, zone
        #: Runs that somebody sees to now, and when the others are looked at again.
        self._seen_to: set[int] = set()
        self._again: dict[int, float] = {}
        self._lock = threading.Lock()
        self._wake = threading.Event()
        outbox.listeners.append(self._settled)
        #: What failed lately in a repository, what is told of one of them to who mends it, and why
        #: nothing more is begun with a provider. Set by who knows.
        #: Told of each session that mends a failure: its machine, provider and id.
        self.begun: Callable[[str, str, str], None] = lambda *_: None
        self.failures: Callable[[str], tuple[Failure, ...]] = lambda _: ()
        self.brief: Callable[[str, int, str], str] = lambda repository, run, words: words
        self.spent: Callable[[str], str] = lambda _: ""
        path.parent.mkdir(parents=True, exist_ok=True)
        with self._open() as db:
            db.execute("PRAGMA journal_mode = WAL")
            db.executescript(_SCHEMA)
            there = {row["name"] for row in db.execute("PRAGMA table_info(runs)").fetchall()}
            if "cause" not in there:
                db.execute("ALTER TABLE runs ADD COLUMN cause INTEGER NOT NULL DEFAULT 0")
                db.execute("ALTER TABLE runs ADD COLUMN workflow TEXT NOT NULL DEFAULT ''")
            waiting = {each.id for each in outbox.told() if each.state == "waiting"}
            for row in db.execute(
                "SELECT id, number FROM runs WHERE state IN ('handing', 'waiting')"
            ).fetchall():
                # The service ended while it handed this over.
                state = "waiting" if row["number"] in waiting else "unsure"
                db.execute("UPDATE runs SET state = ? WHERE id = ?", (state, row["id"]))

    def begin(self) -> None:
        threading.Thread(target=self._go_on, daemon=True, name="automations").start()

    def told(self) -> dict[str, Any]:
        now, zone = self._now(), self._zone()
        why = {each.id: each.problem for each in self._outbox.told()}
        with self._open() as db:
            rows = db.execute("SELECT * FROM automations ORDER BY made_at, id").fetchall()
            runs: dict[str, list[Run]] = {row["id"]: [] for row in rows}
            for run in db.execute("SELECT * FROM runs ORDER BY id DESC").fetchall():
                problem = why.get(run["number"], "") if run["state"] == "waiting" else ""
                told = {name: run[name] for name in Run.model_fields}
                runs[run["automation"]].append(Run(**told | {"problem": problem or run["problem"]}))
        found = []
        for row in rows:
            wanted = Wanted.model_validate_json(row["wanted"])
            following = wanted.when.after(now, zone) if row["is_on"] else None
            found.append(
                Automation(
                    id=row["id"],
                    name=wanted.called(),
                    is_on=bool(row["is_on"]),
                    when=wanted.when,
                    next=_written(following) if following else None,
                    machine=wanted.machine,
                    wish=wanted.wish.model_dump(by_alias=True),
                    condition=wanted.condition,
                    runs=tuple(runs[row["id"]]),
                ).model_dump(mode="json")
            )
        return {"zone": str(zone), "automations": found}

    def helpers(self) -> list[Helper]:
        """The sessions that failures began, or are about to."""
        with self._open() as db:
            rows = db.execute(
                "SELECT runs.*, automations.wanted FROM runs JOIN automations"
                " ON automations.id = runs.automation"
                " WHERE cause != 0 AND state IN ('checking', 'handing', 'waiting', 'begun')"
            ).fetchall()
        return [
            Helper(
                at=row["at"],
                repository=Wanted.model_validate_json(row["wanted"]).wish.repository,
                task="mend",
                run=row["cause"],
                about=row["workflow"],
                machine=row["machine"],
                provider=row["provider"],
                session=row["session"],
                is_automatic=True,
            )
            for row in rows
        ]

    def add(self, wanted: Wanted) -> str:
        id_, now = secrets.token_hex(6), _written(self._now())
        with self._open() as db:
            if db.execute("SELECT count(*) FROM automations").fetchone()[0] >= _MOST:
                raise ConfigError(f"there are {_MOST} automations already")
            db.execute(
                "INSERT INTO automations VALUES (?, ?, 1, ?, ?)",
                (id_, now, now, wanted.model_dump_json(by_alias=True)),
            )
        return id_

    def change(self, id_: str, wanted: Wanted) -> None:
        with self._open() as db:
            before = Wanted.model_validate_json(_row(db, id_)["wanted"])
            db.execute(
                "UPDATE automations SET wanted = ? WHERE id = ?",
                (wanted.model_dump_json(by_alias=True), id_),
            )
            if wanted.when != before.when:
                # What would have been due by other times was never missed.
                self._from_now(db, id_)

    def turn(self, id_: str, *, on: bool) -> None:
        with self._open() as db:
            if bool(_row(db, id_)["is_on"]) == on:
                return
            db.execute("UPDATE automations SET is_on = ? WHERE id = ?", (on, id_))
            self._from_now(db, id_)
        if not on:
            self._withdraw(id_)

    def remove(self, id_: str) -> None:
        with self._open() as db:
            _row(db, id_)
        self._withdraw(id_)
        with self._open() as db:
            db.execute("DELETE FROM automations WHERE id = ?", (id_,))

    def run(self, id_: str) -> None:
        """Now, because its owner says so, whatever its condition is."""
        with self._open() as db:
            db.execute("BEGIN IMMEDIATE")
            wanted = Wanted.model_validate_json(_row(db, id_)["wanted"])
            if _open_runs(db, id_):
                raise ConfigError("it is about to begin already")
            db.execute(
                "INSERT INTO runs (automation, at, state, machine) VALUES (?, ?, 'checking', ?)",
                (id_, _written(self._now()), wanted.machine),
            )
        self._wake.set()

    def work(self) -> None:
        """Claim what is due, and see to what is open. It waits for no machine."""
        now, zone = self._now(), self._zone()
        with self._open() as db:
            rows = db.execute("SELECT * FROM automations WHERE is_on").fetchall()
        for row in rows:
            wanted = Wanted.model_validate_json(row["wanted"])
            if wanted.when.kind == "failure":
                for failure in self.failures(wanted.wish.repository):
                    self._take(row, wanted, failure, now)
            elif due := wanted.when.latest(_read(row["since"]), now, zone):
                self._claim(row, wanted, due, now)
        with self._open() as db:
            found = db.execute("SELECT id FROM runs WHERE state = 'checking'").fetchall()
        for run in (each["id"] for each in found):
            with self._lock:
                if run in self._seen_to or self._again.get(run, 0) > time.monotonic():
                    continue
                self._seen_to.add(run)
            threading.Thread(target=self._see_to, args=(run,), daemon=True, name="run").start()

    def _claim(self, row: sqlite3.Row, wanted: Wanted, due: dt.datetime, now: dt.datetime) -> None:
        """One run for the last time that passed, however many did."""
        with self._open() as db:
            db.execute("BEGIN IMMEDIATE")
            claimed = db.execute(
                "UPDATE automations SET since = ? WHERE id = ? AND since = ? AND is_on",
                (_written(due), row["id"], row["since"]),
            )
            if not claimed.rowcount:
                return
            if now - due > _LATE:
                state = "missed"
            else:
                # Nothing piles up behind one that waits for its machine.
                state = "skipped" if _open_runs(db, row["id"]) else "checking"
            run = db.execute(
                "INSERT OR IGNORE INTO runs (automation, at, due, state, machine)"
                " VALUES (?, ?, ?, ?, ?)",
                (row["id"], _written(now), _written(due), state, wanted.machine),
            )
            if run.rowcount and run.lastrowid:
                _tidy(db, row["id"], run.lastrowid)

    def _take(self, row: sqlite3.Row, wanted: Wanted, failure: Failure, now: dt.datetime) -> None:
        """One run for a failure, and never a second. Where it is not handled, it says why."""
        ended = _read(failure.ended)
        # What failed before it was switched on, or long ago, is for its owner.
        if ended <= _read(row["since"]) or now - ended > _LATE:
            return
        with self._open() as db:
            db.execute("BEGIN IMMEDIATE")
            own = db.execute(
                "SELECT at, state, cause, workflow FROM runs WHERE automation = ? AND cause != 0",
                (row["id"],),
            ).fetchall()
            if any(each["cause"] == failure.run for each in own):
                return
            begun = [each for each in own if each["state"] not in _QUIET]
            today = [each for each in begun if now - _read(each["at"]) < _LATE]
            since = _read(failure.passed) if failure.passed else None
            tried = [
                each
                for each in begun
                if each["workflow"] == failure.workflow
                and (since is None or _read(each["at"]) > since)
            ]
            if failure.hopeless:
                why = failure.hopeless
            elif len(tried) >= _TRIES:
                why = f"it was tried {_TRIES} times already"
            elif len(today) >= wanted.when.most:
                why = f"{wanted.when.most} were handled today already"
            elif _open_runs(db, row["id"]):
                # It is looked at again once that one has begun.
                return
            else:
                why = ""
            run = db.execute(
                "INSERT OR IGNORE INTO runs"
                " (automation, at, due, state, machine, problem, cause, workflow)"
                " VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                (
                    *(row["id"], _written(now), failure.ended, "skipped" if why else "checking"),
                    *(wanted.machine, why, failure.run, failure.workflow),
                ),
            )
            if run.rowcount and run.lastrowid:
                _tidy(db, row["id"], run.lastrowid)

    def _see_to(self, run: int) -> None:
        try:
            self._try(run)
        except (Silent, Busy) as error:
            self._later(run, str(error))
        except ConfigError as error:
            self._end(run, "failed", str(error))
        except Exception:
            self._end(run, "failed", "Touchstone could not begin it")
            raise
        finally:
            with self._lock:
                self._seen_to.discard(run)

    def _try(self, run: int) -> None:
        with self._open() as db:
            row = db.execute("SELECT * FROM runs WHERE id = ?", (run,)).fetchone()
            if row is None:
                return
            wanted = Wanted.model_validate_json(_row(db, row["automation"])["wanted"])
            before = db.execute(
                "SELECT machine, session FROM runs WHERE automation = ? AND state = 'begun'"
                " ORDER BY id DESC LIMIT 1",
                (row["automation"],),
            ).fetchone()
        if row["due"]:
            if before and self._sessions.works(before["machine"], before["session"]):
                if row["cause"]:
                    raise Busy("the session before still works")
                self._end(run, "skipped", "")
                return
            if wanted.condition and not self._holds(run, wanted):
                return
        if row["cause"]:
            provider = wanted.wish.provider or choices.usual(wanted.machine).provider
            if why := self.spent(provider):
                raise Busy(why)
            text = self.brief(wanted.wish.repository, row["cause"], wanted.wish.text)
            wish = wanted.wish.model_copy(update={"text": text})
            wanted = wanted.model_copy(update={"wish": wish})
        self._hand_over(run, wanted)

    def _holds(self, run: int, wanted: Wanted) -> bool:
        """Whether there is something to do. Where there is not, that is how the run ended."""
        self._note("an automation", "automation condition", f"{wanted.machine} {wanted.called()}")
        told = self._sessions.check(wanted.machine, wanted.wish, wanted.condition, _PATIENCE)
        if told["code"] is None:
            raise ConfigError(f"the condition took longer than {_PATIENCE} seconds")
        if told["code"] in _BROKEN:
            raise ConfigError(told["said"] or "the condition cannot be run")
        if told["code"]:
            self._end(run, "nothing", told["said"])
        return not told["code"]

    def _hand_over(self, run: int, wanted: Wanted) -> None:
        wish = wanted.wish
        provider = wish.provider or choices.usual(wanted.machine).provider
        wish = wish.model_copy(update={"provider": provider})
        if wish.apart and wish.work:
            # A branch of its own each time.
            at = self._now().astimezone(self._zone())
            topic = f"{wish.work.topic[:46].rstrip('-')}-{at:%m%d-%H%M}"
            wish = wish.model_copy(update={"work": wish.work.model_copy(update={"topic": topic})})
        # From here on nobody begins it a second time.
        if not self._move(run, "checking", "handing", provider=provider, machine=wanted.machine):
            return
        self._note("an automation", f"session {wish.mode}", f"{wanted.machine} {wanted.called()}")
        try:
            made = self._outbox.put(
                wanted.machine, wish, "", "", lambda number: self._waits(run, number)
            )
        except Silent as error:
            self._end(run, "unsure", str(error))
            return
        if session := made.get("id"):
            self._end(run, "begun", "", session)

    def _waits(self, run: int, number: int) -> None:
        self._move(run, "handing", "waiting", number=number)

    def _settled(self, number: int, session: str, state: str, problem: str) -> None:
        with self._open() as db:
            row = db.execute(
                "SELECT id FROM runs WHERE number = ? AND state = 'waiting'", (number,)
            ).fetchone()
        if row:
            self._end(row["id"], "begun" if session else state, problem, session)

    def _later(self, run: int, problem: str) -> None:
        """The machine is away. It is asked again for a day."""
        with self._open() as db:
            row = db.execute("SELECT at FROM runs WHERE id = ?", (run,)).fetchone()
            if row and self._now() - _read(row["at"]) <= _LATE:
                self._again[run] = time.monotonic() + _AGAIN
                db.execute(
                    "UPDATE runs SET problem = ? WHERE id = ? AND state = 'checking'",
                    (problem, run),
                )
                return
        self._end(run, "failed", problem)

    def _withdraw(self, id_: str) -> None:
        """Take back what has not begun."""
        with self._open() as db:
            db.execute(
                "UPDATE runs SET state = 'withdrawn' WHERE automation = ? AND state = 'checking'",
                (id_,),
            )
            waiting = [each["number"] for each in _open_runs(db, id_) if each["number"]]
        for number in waiting:
            try:
                self._outbox.take_back(number)
            except ConfigError:
                # It was handed over in this moment.
                continue

    def _move(self, run: int, before: State, state: State, **more: Any) -> bool:
        names = ", ".join(f"{name} = ?" for name in ("state", *more))
        with self._open() as db:
            moved = db.execute(
                f"UPDATE runs SET {names} WHERE id = ? AND state = ?",
                (state, *more.values(), run, before),
            )
        return bool(moved.rowcount)

    def _end(self, run: int, state: str, problem: str, session: str = "") -> None:
        with self._open() as db:
            self._again.pop(run, None)
            db.execute(
                "UPDATE runs SET state = ?, problem = ?, session = ?, number = NULL WHERE id = ?"
                " AND state IN ('checking', 'handing', 'waiting')",
                (state, problem, session, run),
            )
            row = db.execute("SELECT * FROM runs WHERE id = ?", (run,)).fetchone()
            if row:
                _tidy(db, row["automation"], run)
        if row and row["cause"] and row["session"]:
            self.begun(row["machine"], row["provider"], row["session"])

    def _from_now(self, db: sqlite3.Connection, id_: str) -> None:
        now = _written(self._now())
        db.execute("UPDATE automations SET since = ? WHERE id = ?", (now, id_))

    def _go_on(self) -> None:
        while True:
            try:
                self.work()
            except Exception:
                # The others are still due tomorrow.
                traceback.print_exc()
            self._wake.wait(_EVERY)
            self._wake.clear()

    @contextmanager
    def _open(self) -> Iterator[sqlite3.Connection]:
        connection = sqlite3.connect(self._path, timeout=30)
        connection.row_factory = sqlite3.Row
        connection.execute("PRAGMA foreign_keys = ON")
        try:
            with connection:
                yield connection
        finally:
            connection.close()


def _row(db: sqlite3.Connection, id_: str) -> sqlite3.Row:
    row: sqlite3.Row | None = db.execute(
        "SELECT * FROM automations WHERE id = ?", (id_,)
    ).fetchone()
    if row is None:
        raise ConfigError("there is no such automation")
    return row


def _open_runs(db: sqlite3.Connection, id_: str) -> list[sqlite3.Row]:
    return db.execute(
        "SELECT * FROM runs WHERE automation = ? AND state IN ('checking', 'handing', 'waiting')",
        (id_,),
    ).fetchall()


def _tidy(db: sqlite3.Connection, id_: str, run: int) -> None:
    """A row of runs of which nothing came is one, and the oldest go."""
    rows = db.execute("SELECT * FROM runs WHERE automation = ? ORDER BY id DESC", (id_,)).fetchall()
    if rows and rows[0]["cause"]:
        # Each is about another failure, and one that is forgotten would be taken again.
        late = _written(_read(rows[0]["at"]) - 2 * _LATE)
        rows = [each for each in rows[:_KEPT]] + [
            each for each in rows[_KEPT:] if each["at"] < late
        ]
    for now, before in pairwise(rows):
        if now["cause"] or before["cause"]:
            continue
        if now["id"] == run and now["state"] in _QUIET and before["state"] == now["state"]:
            db.execute("DELETE FROM runs WHERE id = ?", (before["id"],))
            db.execute("UPDATE runs SET times = ? WHERE id = ?", (before["times"] + 1, run))
    for old in rows[_KEPT:]:
        db.execute(
            "DELETE FROM runs WHERE id = ? AND state NOT IN ('checking', 'handing', 'waiting')",
            (old["id"],),
        )


def _written(at: dt.datetime) -> str:
    return at.astimezone(dt.UTC).isoformat(timespec="milliseconds")


def _read(at: str) -> dt.datetime:
    return dt.datetime.fromisoformat(at)
