"""What each machine is used for, and by whom: its sessions, its CI jobs, its models."""

import datetime as dt
import json
import threading
import time
from collections.abc import Callable, Mapping
from concurrent.futures import ThreadPoolExecutor
from importlib.resources import files
from pathlib import Path
from typing import Any

from pydantic import ValidationError

from touchstone.command import environment, run
from touchstone.config import ConfigError
from touchstone.records import Record

#: Seconds that an answer counts, and how long one is waited for.
_FRESH, _PATIENCE = 6, 40


class Share(Record):
    """What goes together, such as a session with all that it started."""

    kind: str
    name: str = ""
    project: str = ""
    session: str = ""
    #: Of one core, so that it can be more than 1.
    used: float
    memory: float
    #: Bytes on the graphics card.
    graphics: float = 0


class Kept(Record):
    """A model on its disk."""

    name: str
    size: float
    use: str


class Uses(Record):
    at: str | None = None
    problem: str = ""
    shares: tuple[Share, ...] = ()
    models: tuple[Kept, ...] = ()


class Looker:
    """Asks a machine when somebody looks, and tells meanwhile what it knew."""

    def __init__(self, shells: Mapping[str, Callable[[str], list[str]]]) -> None:
        self._shells = shells
        self._script = files(__package__).joinpath("shares.py").read_text(encoding="utf-8")
        self._known = {id_: Uses() for id_ in shells}
        self._asked: dict[str, float] = {}
        self._lock = threading.Lock()
        self._pool = ThreadPoolExecutor(max_workers=max(1, len(shells)))

    def remember(self) -> Any:
        return {id_: each.model_dump(mode="json") for id_, each in self._known.items() if each.at}

    def restore(self, told: Any) -> None:
        for id_ in self._known.keys() & told.keys():
            self._known[id_] = Uses.model_validate(told[id_])

    def of(self, id_: str) -> Uses:
        if id_ not in self._known:
            raise ConfigError("there is no such machine")
        with self._lock:
            is_due = time.monotonic() - self._asked.get(id_, float("-inf")) > _FRESH
            if is_due:
                self._asked[id_] = float("inf")
        if is_due:
            self._pool.submit(self._ask, id_)
        return self._known[id_]

    def _ask(self, id_: str) -> None:
        try:
            answer = run(
                self._shells[id_]('PATH="/opt/homebrew/bin:/usr/local/bin:$PATH" python3 -'),
                cwd=Path.home(),
                timeout=_PATIENCE,
                env=environment("SSH_AUTH_SOCK"),
                stdin=self._script,
            )
            now = dt.datetime.now(dt.UTC).isoformat(timespec="seconds")
            told = json.loads(answer.stdout.strip().rpartition("\n")[2])
            self._known[id_] = Uses.model_validate(told | {"at": now})
        except ValueError, ValidationError, OSError:
            self._known[id_] = self._known[id_].model_copy(
                update={"problem": "this machine does not answer"}
            )
        finally:
            self._asked[id_] = time.monotonic()
