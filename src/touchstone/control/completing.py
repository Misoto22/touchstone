"""What can be put into the words to an agent: commands of its program, and files it works on.

Somebody types and waits for it, so what is known is told at once and looked at again behind that.
A machine is asked for all the names of a folder, and the fitting ones are found here: no letter
that is typed starts anything there.
"""

import heapq
import re
import threading
import time
from collections import OrderedDict
from collections.abc import Callable
from concurrent.futures import Executor
from typing import Any

from touchstone.config import ConfigError

#: Seconds for which an answer is not asked for again, and after one that did not come.
_FRESH, _AWAY = {"commands": 20, "names": 5}, 10
#: The same where there was nothing, which may change as soon as a session is open there.
_NOTHING = 2
#: Folders that are kept, and files that are told at once.
_FOLDERS, _MOST = 12, 30


class _Kept:
    def __init__(self) -> None:
        self.lock = threading.Lock()
        self.told: Any = None
        self.asked = float("-inf")
        self.is_asking = False
        self.problem = ""


class _Name:
    __slots__ = ("is_changed", "last", "path", "small")

    def __init__(self, path: str, is_changed: bool) -> None:
        self.path, self.is_changed, self.small = path, is_changed, path.lower()
        self.last = self.small.rstrip("/").rpartition("/")[2]


class Completing:
    def __init__(self, ask: Callable[..., dict[str, Any]], pool: Executor) -> None:
        self._ask, self._pool = ask, pool
        self._lock = threading.Lock()
        self._kept: OrderedDict[tuple[str, ...], _Kept] = OrderedDict()

    def commands(self, machine: str, folder: str, home: str) -> dict[str, Any]:
        told = self._known(
            ("commands", machine, folder, home),
            lambda: self._ask(machine, "commands", folder=folder, home=home)["commands"],
        )
        return {"commands": told}

    def files(self, machine: str, folder: str, words: str) -> dict[str, Any]:
        told = self._known(
            ("names", machine, folder), lambda: _named(self._ask(machine, "names", folder=folder))
        )
        return {"files": fitting(told, words)}

    def _known(self, key: tuple[str, ...], ask: Callable[[], Any]) -> Any:
        """What was told last. Only where there is nothing yet, it is waited for."""
        with self._lock:
            kept = self._kept.setdefault(key, _Kept())
            self._kept.move_to_end(key)
            while len(self._kept) > _FOLDERS:
                self._kept.popitem(last=False)
            age = time.monotonic() - kept.asked
            if kept.told or (kept.told is not None and age < _NOTHING):
                if age > _FRESH[key[0]] and not kept.is_asking:
                    kept.is_asking = True
                    self._pool.submit(self._renew, kept, ask)
                return kept.told
        # Several letters may have been typed meanwhile, and one answer is for all of them.
        with kept.lock:
            age = time.monotonic() - kept.asked
            if not kept.told and (kept.told is None or age >= _NOTHING):
                if kept.problem and age < _AWAY:
                    raise ConfigError(kept.problem)
                self._renew(kept, ask)
                if kept.problem:
                    raise ConfigError(kept.problem)
            return kept.told

    @staticmethod
    def _renew(kept: _Kept, ask: Callable[[], Any]) -> None:
        try:
            kept.told, kept.problem = ask(), ""
        except ConfigError as error:
            kept.problem = str(error)
        finally:
            kept.asked, kept.is_asking = time.monotonic(), False


def _named(told: dict[str, Any]) -> list[_Name]:
    """The files, and the folders they are in, which end with a stroke."""
    changed, folders = set(told["changed"]), {}
    for name in told["names"]:
        at = name.rfind("/")
        while at > 0 and name[: at + 1] not in folders:
            folders[name[: at + 1]] = None
            at = name.rfind("/", 0, at)
    return [_Name(each, each in changed) for each in (*told["names"], *folders)]


def fitting(names: list[_Name], words: str, most: int = _MOST) -> list[str]:
    """Those that have the letters in this order, the ones first that are meant most likely."""
    words = words.lower()
    if not words:
        # What is worked on now, and then what lies at the top.
        found = heapq.nsmallest(
            most, names, key=lambda e: (not e.is_changed, e.small.rstrip("/").count("/"), e.small)
        )
        return [each.path for each in found]
    # Each letter is sought from where the last one was found, and never again before that.
    loose = re.compile("".join(f"[^{re.escape(each)}]*{re.escape(each)}" for each in words), re.S)

    def rank(name: _Name) -> int | None:
        small, last = name.small, name.last
        if words in small:
            at = last.find(words)
            if at == 0:
                return 0 if last.partition(".")[0] == words or last == words else 1
            if small.startswith(words) or "/" + words in small:
                return 2
            return 3 if at > 0 else 4
        if not loose.match(small):
            return None
        return 5 if loose.match(last) else 6

    ranked = [(rank(each), each) for each in names]
    # Letters that are strewn over a whole path are a guess, for where there is nothing better.
    last = 5 if any(r is not None and r < 6 for r, _ in ranked) else 6
    found_ = heapq.nsmallest(
        most,
        (
            (r, not e.is_changed, len(e.small), e.small, e.path)
            for r, e in ranked
            if r is not None and r <= last
        ),
    )
    return [each[-1] for each in found_]
