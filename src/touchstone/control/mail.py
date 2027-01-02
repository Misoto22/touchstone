"""What sessions wrote to each other, and how much of that there may be.

Two agents that answer each other can go on for ever, and each message costs a turn. So a
conversation stops after a few messages until the owner says something in one of its sessions, and
there are only so many in an hour and a day. Each is handed over once at most: where it is not
known whether it arrived, it is not sent again.
"""

import contextlib
import hashlib
import secrets
import sqlite3
import threading
import time
from collections.abc import Callable, Iterator
from contextlib import contextmanager
from pathlib import Path
from typing import Any, Literal

from touchstone.config import ConfigError
from touchstone.records import Record

Way = Literal["ask", "tell", "reply"]
#: `held` waits for the owner, `ended` waited too long, and of `unsure` nobody knows whether it
#: arrived.
State = Literal["waiting", "held", "going", "delivered", "unsure", "failed", "stopped", "ended"]

#: Messages of two sessions without a word of the owner, and of them in a day.
HOPS, A_DAY = 6, 20
#: Messages of one session in an hour, and characters in one.
AN_HOUR, LONGEST = 10, 4_000
#: Seconds in which the same words are not sent twice, after which one waited too long, and for
#: which all of it is kept.
_AGAIN, _WAITED, _KEPT = 600, 86_400, 30 * 86_400
#: Messages of a conversation that are told.
_TOLD = 60

_SCHEMA = """
CREATE TABLE IF NOT EXISTS keys (
    key TEXT PRIMARY KEY, session TEXT NOT NULL UNIQUE
);
CREATE TABLE IF NOT EXISTS pairs (
    pair TEXT PRIMARY KEY, one TEXT NOT NULL, other TEXT NOT NULL,
    hops INTEGER NOT NULL DEFAULT 0, is_stopped INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE IF NOT EXISTS letters (
    number INTEGER PRIMARY KEY AUTOINCREMENT, at REAL NOT NULL, request TEXT NOT NULL UNIQUE,
    pair TEXT NOT NULL, way TEXT NOT NULL, sender TEXT NOT NULL, receiver TEXT NOT NULL,
    text TEXT NOT NULL, answers INTEGER, state TEXT NOT NULL, problem TEXT NOT NULL DEFAULT ''
);
CREATE INDEX IF NOT EXISTS letters_by_pair ON letters (pair, number);
CREATE INDEX IF NOT EXISTS letters_by_state ON letters (state);
CREATE INDEX IF NOT EXISTS letters_by_sender ON letters (sender, number);
"""


class Place(Record):
    """A session, wherever it is."""

    machine: str
    provider: str
    id: str

    def __str__(self) -> str:
        return f"{self.machine} {self.provider} {self.id}"

    @classmethod
    def read(cls, text: str) -> Place:
        machine, provider, id_ = text.split(" ")
        return cls(machine=machine, provider=provider, id=id_)


class Letter(Record):
    number: int
    #: Seconds since 1970.
    at: float
    pair: str
    way: Way
    sender: Place
    receiver: Place
    text: str
    #: The number of the one that asked.
    answers: int | None
    state: State
    problem: str


class Thread(Record):
    """All that two sessions wrote to each other lately, the first first."""

    pair: str
    other: Place
    is_stopped: bool
    letters: tuple[Letter, ...]


class Mailbox:
    def __init__(self, path: Path, clock: Callable[[], float] = time.time) -> None:
        self._path, self._clock = path, clock
        self._lock = threading.Lock()
        path.parent.mkdir(parents=True, exist_ok=True)
        # What agents write to each other is in there.
        path.touch(mode=0o600)
        with self._open() as db:
            db.execute("PRAGMA journal_mode = WAL")
            db.executescript(_SCHEMA)
            # The service ended while it handed these over.
            db.execute("UPDATE letters SET state = 'unsure' WHERE state = 'going'")
            db.execute("DELETE FROM letters WHERE at < ?", (clock() - _KEPT,))

    def key_of(self, place: Place | None) -> str:
        """What a session shows when it writes: the one it has, or another that nobody had."""
        with self._open() as db:
            row = db.execute("SELECT key FROM keys WHERE session = ?", (str(place),)).fetchone()
        return row["key"] if row else secrets.token_urlsafe(24)

    def give(self, key: str, place: Place) -> None:
        """A session that has one already was open before, and keeps it."""
        with self._open() as db:
            db.execute("INSERT OR IGNORE INTO keys VALUES (?, ?)", (key, str(place)))

    def whose(self, key: str) -> Place | None:
        with self._open() as db:
            row = db.execute("SELECT session FROM keys WHERE key = ?", (key,)).fetchone()
        return Place.read(row["session"]) if row else None

    def take(
        self,
        request: str,
        way: Way,
        sender: Place,
        receiver: Place,
        text: str,
        answers: int | None = None,
    ) -> Letter:
        """Take in a message, or say why not. The same request gives the same message again."""
        now, pair = self._clock(), _pair(sender, receiver)
        if not text.strip():
            raise ConfigError("There is nothing in it.")
        if len(text) > LONGEST:
            raise ConfigError(
                f"It has {len(text)} characters, and at most {LONGEST} can be sent. Say less, or "
                "name the files where the rest is."
            )
        with self._lock, self._open() as db:
            if row := db.execute("SELECT * FROM letters WHERE request = ?", (request,)).fetchone():
                return _letter(row)
            _end_old(db, now)

            def count(what: str, *given: Any) -> int:
                found = db.execute(f"SELECT count(*) AS n FROM letters WHERE {what}", given)
                return int(found.fetchone()["n"])

            one, other = sorted((str(sender), str(receiver)))
            db.execute(
                "INSERT OR IGNORE INTO pairs (pair, one, other) VALUES (?, ?, ?)",
                (pair, one, other),
            )
            between = db.execute("SELECT * FROM pairs WHERE pair = ?", (pair,)).fetchone()
            if between["is_stopped"]:
                raise ConfigError("The owner stopped this conversation. Go on without it.")
            if count(
                "sender = ? AND receiver = ? AND text = ? AND at > ?",
                *(str(sender), str(receiver), text, now - _AGAIN),
            ):
                raise ConfigError("You sent exactly this already. It was not sent again.")
            if count("sender = ? AND at > ?", str(sender), now - 3_600) >= AN_HOUR:
                raise ConfigError(
                    f"This session wrote {AN_HOUR} messages in an hour, which is the most. Go on "
                    "without others, or say in your answer what you need."
                )
            if count("pair = ? AND at > ?", pair, now - 86_400) >= A_DAY:
                raise ConfigError(
                    f"These two sessions wrote {A_DAY} messages in a day, which is the most. Say "
                    "in your answer what is still open."
                )
            if count("pair = ? AND state = 'held'", pair):
                raise ConfigError(
                    "This conversation waits for a word of the owner. Say in your answer what is "
                    "still open."
                )
            if answers is not None:
                _check_answer(db, answers, sender)
            row = db.execute(
                "INSERT INTO letters (at, request, pair, way, sender, receiver, text, answers,"
                " state) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?) RETURNING *",
                (
                    *(now, request, pair, way, str(sender), str(receiver), text, answers),
                    "held" if between["hops"] >= HOPS else "waiting",
                ),
            ).fetchone()
            db.execute("UPDATE pairs SET hops = hops + 1 WHERE pair = ?", (pair,))
            return _letter(row)

    def owner_spoke(self, place: Place) -> bool:
        """The owner said something in a session. Gives whether mail can go on because of that."""
        name = str(place)
        with self._lock, self._open() as db:
            # What is released counts as the first of the next ones.
            db.execute(
                "UPDATE pairs SET hops = (SELECT count(*) FROM letters WHERE"
                " letters.pair = pairs.pair AND state = 'held') WHERE ? IN (one, other)",
                (name,),
            )
            released = db.execute(
                "UPDATE letters SET state = 'waiting' WHERE state = 'held' AND ? IN"
                " (sender, receiver)",
                (name,),
            ).rowcount
        return released > 0

    def stop(self, pair: str, *, is_stopped: bool) -> None:
        """Nothing more goes between two sessions, also not what waits. Or it may again."""
        with self._lock, self._open() as db:
            changed = db.execute(
                "UPDATE pairs SET is_stopped = ?, hops = 0 WHERE pair = ?", (is_stopped, pair)
            ).rowcount
            if not changed:
                raise ConfigError("there is no such conversation")
            if is_stopped:
                db.execute(
                    "UPDATE letters SET state = 'stopped' WHERE pair = ? AND state IN"
                    " ('waiting', 'held')",
                    (pair,),
                )

    def waiting(self, receiver: Place | None = None) -> list[Letter]:
        """What has to be handed over, the first first."""
        only, given = (" AND receiver = ?", (str(receiver),)) if receiver else ("", ())
        with self._lock, self._open() as db:
            _end_old(db, self._clock())
            rows = db.execute(
                f"SELECT * FROM letters WHERE state = 'waiting'{only} ORDER BY number", given
            ).fetchall()
        return [_letter(row) for row in rows]

    def begin(self, number: int) -> bool:
        """Nobody else hands it over from now on. Gives whether it still waited."""
        return self._mark(number, "going", "", was="waiting")

    def mark(self, number: int, state: State, problem: str = "") -> None:
        self._mark(number, state, problem, was="going")

    def _mark(self, number: int, state: State, problem: str, was: State) -> bool:
        with self._lock, self._open() as db:
            return bool(
                db.execute(
                    "UPDATE letters SET state = ?, problem = ? WHERE number = ? AND state = ?",
                    (state, problem, number, was),
                ).rowcount
            )

    def find(self, number: int) -> Letter | None:
        with self._open() as db:
            row = db.execute("SELECT * FROM letters WHERE number = ?", (number,)).fetchone()
        return _letter(row) if row else None

    def sent(self, sender: Place, text: str) -> list[Letter]:
        """What a session wrote with exactly these words."""
        with self._open() as db:
            rows = db.execute(
                "SELECT * FROM letters WHERE sender = ? AND text = ? ORDER BY number",
                (str(sender), text),
            ).fetchall()
        return [_letter(row) for row in rows]

    def threads(self, place: Place) -> list[Thread]:
        """The conversations of a session, the latest first."""
        with self._open() as db:
            pairs = db.execute(
                "SELECT pairs.*, (SELECT max(number) FROM letters WHERE letters.pair = pairs.pair)"
                " AS last FROM pairs WHERE ? IN (one, other) AND last IS NOT NULL"
                " ORDER BY last DESC",
                (str(place),),
            ).fetchall()
            return [
                Thread(
                    pair=pair["pair"],
                    other=Place.read(pair["other"] if pair["one"] == str(place) else pair["one"]),
                    is_stopped=bool(pair["is_stopped"]),
                    letters=tuple(
                        _letter(row)
                        for row in reversed(
                            db.execute(
                                "SELECT * FROM letters WHERE pair = ? ORDER BY number DESC LIMIT ?",
                                (pair["pair"], _TOLD),
                            ).fetchall()
                        )
                    ),
                )
                for pair in pairs
            ]

    @contextmanager
    def _open(self) -> Iterator[sqlite3.Connection]:
        with contextlib.closing(sqlite3.connect(self._path, timeout=30)) as connection:
            connection.row_factory = sqlite3.Row
            with connection:
                yield connection


def _pair(one: Place, other: Place) -> str:
    """The same for both of them, whoever writes."""
    both = "\n".join(sorted((str(one), str(other))))
    return hashlib.sha256(both.encode()).hexdigest()[:16]


def _check_answer(db: sqlite3.Connection, number: int, sender: Place) -> None:
    row = db.execute(
        "SELECT way FROM letters WHERE number = ? AND receiver = ?", (number, str(sender))
    ).fetchone()
    if row is None:
        raise ConfigError("This session got no message with that id.")
    if row["way"] != "ask":
        raise ConfigError("That message wants no answer. Nothing was sent.")
    if db.execute("SELECT 1 FROM letters WHERE answers = ?", (number,)).fetchone():
        raise ConfigError("That message was answered already. Nothing was sent.")


def _end_old(db: sqlite3.Connection, now: float) -> None:
    db.execute(
        "UPDATE letters SET state = 'ended' WHERE state IN ('waiting', 'held') AND at < ?",
        (now - _WAITED,),
    )


def _letter(row: sqlite3.Row) -> Letter:
    told = {name: row[name] for name in Letter.model_fields}
    return Letter.model_validate(
        told | {"sender": Place.read(row["sender"]), "receiver": Place.read(row["receiver"])}
    )
