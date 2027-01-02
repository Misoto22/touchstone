"""Answers from elsewhere that take a while: the last one is told at once, and asked for again."""

import datetime as dt
import logging
import threading
import time
from collections.abc import Callable
from concurrent.futures import ThreadPoolExecutor
from typing import Any

from pydantic import TypeAdapter

from touchstone.records import Record

_log = logging.getLogger(__name__)


class Answer[T](Record):
    """What was last heard. Without a value nobody has answered yet."""

    value: T | None = None
    asked: str | None = None
    #: Why the last time brought nothing. An older value stays beside it.
    problem: str = ""


class Kept[K, T]:
    """One answer for each key, asked for at most every `fresh` seconds and never twice at once."""

    def __init__(
        self, ask: Callable[[K], T], *, fresh: float, at_once: int = 4, kind: Any = Any
    ) -> None:
        """`kind` is that of the values, for reading them again after a restart."""
        self._ask, self._fresh, self._kind = ask, fresh, kind
        self._known: dict[K, Answer[T]] = {}
        self._asked: dict[K, float] = {}
        self._going: set[K] = set()
        self._lock = threading.Lock()
        self._pool = ThreadPoolExecutor(max_workers=at_once, thread_name_prefix="kept")

    def of(self, key: K) -> Answer[T]:
        with self._lock:
            old = time.monotonic() - self._asked.get(key, float("-inf")) > self._fresh
            if old and key not in self._going:
                self._going.add(key)
                self._pool.submit(self._renew, key)
            return self._known.get(key) or Answer()

    def known(self, key: K) -> Answer[T]:
        """The same without asking for it."""
        return self._known.get(key) or Answer()

    def remember(self) -> Any:
        return [[key, each.model_dump(mode="json")] for key, each in list(self._known.items())]

    def restore(self, told: Any) -> None:
        read = TypeAdapter(Answer[self._kind])
        self._known = {
            tuple(key) if isinstance(key, list) else key: read.validate_python(each)
            for key, each in told
        }

    def forget(self) -> None:
        """Whatever is told next is asked for first."""
        with self._lock:
            self._asked.clear()

    def settle(self) -> None:
        """Wait until nothing is asked any more."""
        self._pool.shutdown()

    def _renew(self, key: K) -> None:
        now = dt.datetime.now(dt.UTC).isoformat(timespec="seconds")
        before = self._known.get(key) or Answer()
        try:
            after = Answer(value=self._ask(key), asked=now)
        except Exception as error:
            # Whoever asks next is told why, and it is tried again when it is time.
            _log.warning("%s: %s", key, error)
            after = before.model_copy(update={"problem": str(error)[:300] or type(error).__name__})
        with self._lock:
            self._known[key] = after
            self._asked[key] = time.monotonic()
            self._going.discard(key)
