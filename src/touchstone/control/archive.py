"""Sessions their owner has put away. Their records stay where the programs keep them."""

import json
import threading
import time
from pathlib import Path

from pydantic import TypeAdapter

from touchstone.machine import states_directory

_KEPT = "archived-sessions.json"
#: When each was put away, in seconds since 1970, by machine, provider and id.
_MARKS = TypeAdapter(dict[str, float])
#: In place of when: it was begun beside another one, and stays out of sight until it is kept.
_ASIDE = 1e12
#: Its owner took it back, so it stays even if its work is merged.
_STAYS = 0.0
#: Seconds that somebody has to say something more once the work of a session is merged.
_AFTER = 3600


class Archive:
    def __init__(self) -> None:
        self._lock = threading.Lock()

    def put(self, machine: str, provider: str, session: str, *, away: bool) -> None:
        self._mark(machine, provider, session, time.time() if away else _STAYS)

    def _mark(self, machine: str, provider: str, session: str, mark: float | None) -> None:
        with self._lock:
            marks = self.marks()
            if mark is not None:
                marks[_key(machine, provider, session)] = mark
            else:
                marks.pop(_key(machine, provider, session), None)
            path = _path()
            path.parent.mkdir(parents=True, exist_ok=True)
            fresh = path.with_suffix(".new")
            fresh.write_text(json.dumps(marks, indent=2), encoding="utf-8")
            fresh.replace(path)

    def put_aside(self, machine: str, provider: str, session: str) -> None:
        self._mark(machine, provider, session, _ASIDE)

    def take_in(self, machine: str, provider: str, session: str) -> None:
        """Its owner goes on with it as with any other, so it is no longer beside another one."""
        if self.marks().get(_key(machine, provider, session)) == _ASIDE:
            self._mark(machine, provider, session, None)

    def marks(self) -> dict[str, float]:
        try:
            return _MARKS.validate_json(_path().read_bytes())
        except FileNotFoundError:
            return {}


def is_away(marks: dict[str, float], session: dict, *, is_merged: bool = False) -> bool:
    """One that somebody went on with since is back by itself."""
    mark = marks.get(_key(session["machine"], session["provider"], session["id"]))
    if mark == _ASIDE:
        return True
    if mark is None:
        idle = time.time() - session["updated"]
        return is_merged and not session["is_running"] and idle > _AFTER
    return not session["is_running"] and session["updated"] <= mark


def _key(machine: str, provider: str, session: str) -> str:
    return f"{machine} {provider} {session}"


def _path() -> Path:
    return states_directory() / _KEPT
