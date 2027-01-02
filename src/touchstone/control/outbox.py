"""What was said to sessions and could not be handed over yet.

A machine may be off, too many at once slow each other down, and some words are only for when a
session is done with what it does. They wait here, on disk, in the order they were said or were
put in since. Each is handed over once at most: where it is not known whether it arrived, it is
not sent again, and the owner is told.
"""

import datetime as dt
import sqlite3
import threading
import time
from collections.abc import Callable, Iterator
from contextlib import contextmanager
from pathlib import Path
from typing import Annotated, Any

from pydantic import Field, StringConstraints

from touchstone.config import ConfigError
from touchstone.control.sessions import Begin, Busy, Silent
from touchstone.records import Record

_SCHEMA = """
CREATE TABLE IF NOT EXISTS outbox (
    id INTEGER PRIMARY KEY, at TEXT NOT NULL, machine TEXT NOT NULL, provider TEXT NOT NULL,
    session TEXT NOT NULL, wish TEXT NOT NULL, state TEXT NOT NULL, problem TEXT NOT NULL,
    place INTEGER NOT NULL DEFAULT 0
);
"""
#: Seconds between two looks, and days after which nobody waits for an answer any more.
_EVERY, _LONGEST = 5, 3


class Waiting(Record):
    id: int
    at: str
    machine: str
    provider: str
    #: Empty: a new one.
    session: str
    text: str
    folder: str
    #: `waiting`, `going`, `failed`, or `unsure` where nobody knows whether it arrived.
    state: str
    problem: str
    #: For when the session is done with what it does.
    later: bool
    #: How many files go along.
    files: int


class Rewrite(Record):
    """What becomes of something that waits. What is not named stays."""

    text: Annotated[str, StringConstraints(max_length=120_000)] | None = None
    #: How many wait for the same session before it.
    place: Annotated[int, Field(ge=0)] | None = None
    #: Into what the session does now, and before all others.
    now: bool = False


class Outbox:
    def __init__(
        self,
        path: Path,
        send: Callable[[str, Begin, str, str], str],
        holds: Callable[[str, str], str],
        rests: Callable[[str, str, str], bool] | None = None,
    ) -> None:
        """`send` hands over at once. `holds`: why a machine takes nothing for a session now, or
        nothing. `rests` waits a while for a session that works, and says whether it is done."""
        self._path, self._send, self._holds, self._rests = path, send, holds, rests
        #: The sessions that somebody waits for now.
        self._heard: set[tuple[str, str]] = set()
        self._hearing = threading.Lock()
        #: Told what became of what had to wait: its number, the session, and otherwise `failed`,
        #: `unsure` or `withdrawn` with the reason.
        self.listeners: list[Callable[[int, str, str, str], None]] = []
        #: One at a time, so that what was said first arrives first.
        self._lock = threading.Lock()
        path.parent.mkdir(parents=True, exist_ok=True)
        with self._open() as db:
            db.execute("PRAGMA journal_mode = WAL")
            db.executescript(_SCHEMA)
            # Before the order could be changed it was that of the numbers.
            if "place" not in {row[1] for row in db.execute("PRAGMA table_info(outbox)")}:
                db.execute("ALTER TABLE outbox ADD COLUMN place INTEGER NOT NULL DEFAULT 0")
                db.execute("UPDATE outbox SET place = id")
            # The service ended while it handed these over.
            db.execute("UPDATE outbox SET state = 'unsure' WHERE state = 'going'")

    def begin(self) -> None:
        threading.Thread(target=self._go_on, daemon=True, name="outbox").start()

    def put(
        self,
        machine: str,
        wish: Begin,
        provider: str,
        session: str,
        known: Callable[[int], None] = lambda _: None,
    ) -> dict[str, Any]:
        """Hand it over now, or keep it. Gives the session, or the number it waits under.

        `known` gets that number before anything is handed over.
        """
        with self._lock:
            with self._open() as db:
                now = dt.datetime.now(dt.UTC).isoformat(timespec="milliseconds")
                given = wish.model_dump_json(by_alias=True)
                row = (now, machine, provider, session, given)
                number = db.execute(
                    "INSERT INTO outbox (at, machine, provider, session, wish, state, problem)"
                    " VALUES (?, ?, ?, ?, ?, 'waiting', '')",
                    row,
                ).lastrowid
                db.execute("UPDATE outbox SET place = id WHERE id = ?", (number,))
            assert number is not None
            known(number)
            try:
                made = self._hand_over(number)
            except ConfigError:
                # Whoever said it is still there to hear why.
                self._drop(number)
                raise
        return {"id": made} if made else {"waiting": number}

    def told(self) -> list[Waiting]:
        with self._open() as db:
            rows = db.execute("SELECT * FROM outbox ORDER BY place, id").fetchall()
        return [_told(row) for row in rows]

    def take_back(self, number: int) -> None:
        with self._lock:
            if not self._drop(number):
                raise ConfigError("it does not wait any more")
            self._tell(number, "", "withdrawn", "")

    def rewrite(self, number: int, wish: Rewrite) -> None:
        """Change what waits, and hand it over where that is wanted now."""
        with self._lock:
            with self._open() as db:
                row = db.execute(
                    "SELECT * FROM outbox WHERE id = ? AND state IN ('waiting', 'failed')",
                    (number,),
                ).fetchone()
                if row is None:
                    raise ConfigError("it does not wait any more")
                said = Begin.model_validate_json(row["wish"])
                change = {} if wish.text is None else {"text": wish.text}
                change |= {"later": False} if wish.now else {}
                # It is looked at again as if it had come from the owner just so.
                said = Begin.model_validate(said.model_dump(by_alias=True) | change)
                db.execute(
                    "UPDATE outbox SET wish = ?, state = 'waiting', problem = '' WHERE id = ?",
                    (said.model_dump_json(by_alias=True), number),
                )
                if wish.place is not None or wish.now:
                    _put_at(db, row, 0 if wish.now else wish.place or 0)
            if wish.now:
                try:
                    if made := self._hand_over(number):
                        self._tell(number, made, "", "")
                except ConfigError as error:
                    self._fail(number, error)

    def work(self) -> None:
        """Hand over all that can be."""
        for waiting in self.told():
            if waiting.state != "waiting" or (waiting.machine, waiting.session) in self._heard:
                continue
            with self._lock:
                try:
                    if made := self._hand_over(waiting.id):
                        self._tell(waiting.id, made, "", "")
                except ConfigError as error:
                    self._fail(waiting.id, error)

    def _hand_over(self, number: int) -> str:
        """The session, or nothing where it has to wait."""
        with self._open() as db:
            row = db.execute(
                "SELECT * FROM outbox WHERE id = ? AND state = 'waiting'", (number,)
            ).fetchone()
            if row is None:
                return ""
            before = db.execute(
                "SELECT wish FROM outbox WHERE (place, id) < (?, ?) AND machine = ?"
                " AND session = ? AND session != '' AND state IN ('waiting', 'unsure')",
                (row["place"], number, row["machine"], row["session"]),
            ).fetchall()
        wish = Begin.model_validate_json(row["wish"])
        # What is for now passes by what is for later.
        first = [each for each in before if wish.waits or not _wish(each).waits]
        where = row["machine"], row["session"]
        age = dt.datetime.now(dt.UTC) - dt.datetime.fromisoformat(row["at"])
        if age > dt.timedelta(days=_LONGEST):
            raise ConfigError("it waited too long")
        if why := "something said before it waits" if first else self._holds(*where):
            self._mark(number, "waiting", "" if first and wish.waits else why)
            return ""
        self._mark(number, "going")
        try:
            made = self._send(row["machine"], wish, row["provider"], row["session"])
        except Busy as error:
            # That it works is what those wait for which are for later, and nothing wrong.
            self._mark(number, "waiting", "" if wish.waits else str(error))
            self._listen(row["machine"], row["provider"], row["session"])
            return ""
        self._drop(number)
        return made

    def _fail(self, number: int, error: ConfigError) -> None:
        state = "unsure" if isinstance(error, Silent) else "failed"
        self._mark(number, state, str(error))
        self._tell(number, "", state, str(error))

    def _listen(self, machine: str, provider: str, session: str) -> None:
        """Be there as soon as the session is done, without asking it again and again."""
        with self._hearing:
            if self._rests is None or not session or (machine, session) in self._heard:
                return
            self._heard.add((machine, session))
        ear = threading.Thread(
            target=self._hear, args=(machine, provider, session), daemon=True, name="outbox-ear"
        )
        ear.start()

    def _hear(self, machine: str, provider: str, session: str) -> None:
        assert self._rests is not None
        try:
            while self._is_awaited(machine, session):
                if self._rests(machine, provider, session):
                    break
        except ConfigError:
            # It is away, and the usual look finds out when it is back.
            time.sleep(_EVERY)
        finally:
            with self._hearing:
                self._heard.discard((machine, session))
        self.work()

    def _is_awaited(self, machine: str, session: str) -> bool:
        return any(
            (each.machine, each.session, each.state) == (machine, session, "waiting")
            for each in self.told()
        )

    def _tell(self, number: int, session: str, state: str, problem: str) -> None:
        for listener in self.listeners:
            listener(number, session, state, problem)

    def _mark(self, number: int, state: str, problem: str = "") -> None:
        with self._open() as db:
            db.execute(
                "UPDATE outbox SET state = ?, problem = ? WHERE id = ?", (state, problem, number)
            )

    def _drop(self, number: int) -> bool:
        with self._open() as db:
            return bool(db.execute("DELETE FROM outbox WHERE id = ?", (number,)).rowcount)

    def _go_on(self) -> None:
        while True:
            time.sleep(_EVERY)
            self.work()

    @contextmanager
    def _open(self) -> Iterator[sqlite3.Connection]:
        connection = sqlite3.connect(self._path, timeout=30)
        connection.row_factory = sqlite3.Row
        try:
            with connection:
                yield connection
        finally:
            connection.close()


def _wish(row: sqlite3.Row) -> Begin:
    return Begin.model_validate_json(row["wish"])


def _put_at(db: sqlite3.Connection, row: sqlite3.Row, place: int) -> None:
    """Give one another place among those that wait for the same session."""
    same = db.execute(
        "SELECT id, place FROM outbox WHERE machine = ? AND session = ? ORDER BY place, id",
        (row["machine"], row["session"]),
    ).fetchall()
    order = [each["id"] for each in same if each["id"] != row["id"]]
    order.insert(place, row["id"])
    for id_, each in zip(order, same, strict=True):
        db.execute("UPDATE outbox SET place = ? WHERE id = ?", (each["place"], id_))


def _told(row: sqlite3.Row) -> Waiting:
    wish = _wish(row)
    return Waiting(
        **{name: row[name] for name in ("id", "at", "machine", "provider", "session")},
        text=wish.text,
        folder=wish.folder or wish.repository,
        state=row["state"],
        problem=row["problem"],
        later=wish.waits,
        files=len(wish.files),
    )
