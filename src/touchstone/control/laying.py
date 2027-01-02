"""Brings every machine to the skills and MCP servers that the owner keeps for all of them."""

import hashlib
import json
import threading
import time
from collections.abc import Sequence
from concurrent.futures import ThreadPoolExecutor
from typing import Any, Protocol

from touchstone import kit, shelf
from touchstone.config import ConfigError
from touchstone.control.there_lay import digest

#: Seconds until a machine that could not be brought to it is tried again.
_AGAIN = 120
#: Letters of files that go to a machine at a time.
_LOAD = 8_000_000


class _Machines(Protocol):
    def lay(self, id_: str, deed: str, **given: Any) -> dict[str, Any]: ...
    def kit(self, id_: str) -> dict[str, Any]: ...
    def look_at_kit(self, *, again: bool = False) -> None: ...


class Laying:
    def __init__(self, sessions: _Machines, machines: Sequence[str]) -> None:
        self._sessions, self._machines = sessions, tuple(machines)
        self._pool = ThreadPoolExecutor(max_workers=max(1, len(self._machines)))
        self._locks = {id_: threading.Lock() for id_ in self._machines}
        self._tried: dict[str, float] = {}

    def all(self) -> None:
        for id_ in self._machines:
            self._soon(id_)

    def follow(self, told: Sequence[dict[str, Any]]) -> None:
        """A machine that was away, or is new, catches up as soon as it is seen."""
        mark = _wanted()["mark"]
        if not mark:
            # Settings that were lost, or not brought along yet, are no wish to have nothing.
            return
        for each in told:
            late = time.monotonic() - self._tried.get(each["machine"], float("-inf")) > _AGAIN
            if each["is_asked"] and not each["problem"] and each.get("mark", "") != mark and late:
                self._soon(each["machine"])

    def take(self, id_: str, names: tuple[str, ...]) -> None:
        shelf.put(self._sessions.lay(id_, "pack", names=names)["packs"])
        # The owner said so for this machine. On others, what differs stays until they say it there.
        self.bring(id_, replace=names)

    def bring(self, id_: str, replace: tuple[str, ...] = ()) -> None:
        with self._locks[id_]:
            self._tried[id_] = time.monotonic()
            wanted, packs = _wanted(), shelf.packs()
            skills = {name: digest(pack) for name, pack in packs.items()}
            given: dict[str, Any] = {**wanted, "skills": skills, "replace": replace}
            given["connected"] = [
                each["line"]
                for each in self._sessions.kit(id_).get("servers", ())
                if each["name"].startswith("claude.ai ") and each["line"]
            ]
            missing = self._sessions.lay(id_, "lay", **given)["missing"]
            while missing:
                load: dict[str, shelf.Pack] = {}
                size = 0
                for name in missing:
                    more = sum(len(content) for content, _ in packs[name].values())
                    if load and size + more > _LOAD:
                        break
                    load[name], size = packs[name], size + more
                left = self._sessions.lay(id_, "lay", packs=load, **given)["missing"]
                if len(left) >= len(missing):
                    raise ConfigError("the machine does not take these skills")
                missing = left

    def _soon(self, id_: str) -> None:
        self._tried[id_] = time.monotonic()
        self._pool.submit(self._try, id_)

    def _try(self, id_: str) -> None:
        try:
            self.bring(id_)
        except ConfigError:
            # It says itself that it does not answer, and is tried again when it does.
            return
        self._sessions.look_at_kit()


def _wanted() -> dict[str, Any]:
    """What is kept for all, and a word that changes with it. Nothing at all has no such word."""
    kept = kit.load()
    off = {name for name, on in kept.usual.servers.items() if not on}
    servers = [each.model_dump(mode="json") for each in kept.servers if each.name not in off]
    skills = {name: digest(pack) for name, pack in shelf.packs().items()}
    what = json.dumps([servers, skills], sort_keys=True) if servers or skills else ""
    return {"servers": servers, "mark": what and hashlib.sha256(what.encode()).hexdigest()[:16]}
