"""The worktrees of each machine: what is in them that is nowhere else, and putting them away."""

import datetime as dt
import logging
import threading
import time
from collections.abc import Sequence
from concurrent.futures import ThreadPoolExecutor
from typing import Annotated, Any

from pydantic import Field, StringConstraints

from touchstone.config import ConfigError
from touchstone.control.sessions import Sessions
from touchstone.records import Record

_log = logging.getLogger(__name__)

#: Seconds that a list counts while somebody looks at it, and that a size does.
_FRESH, _MEASURED = 20, 21_600
#: What is told of a worktree by the machine it is on.
_TOLD = ("folder", "project", "branch", "base", "is_main", "made", "files", "commits")
_STATE = ("is_merged", "is_new", "why", "by")


class Away(Record):
    """What the app sends: the worktrees to put away."""

    folders: Annotated[
        tuple[Annotated[str, StringConstraints(max_length=1_000)], ...],
        Field(min_length=1, max_length=500),
    ]


class Tree(Record):
    folder: str
    project: str
    #: Empty: none is checked out.
    branch: str
    #: The branch that the others go into.
    base: str
    is_main: bool
    #: When it was made, in seconds since 1970.
    made: float
    #: Files that are not committed, and commits that are neither on the remote nor merged.
    files: int
    commits: int
    #: All of it went into the base, or nothing was committed in it yet.
    is_merged: bool
    is_new: bool
    #: Why it cannot be put away: it is the `main` one, a `session` is at work, a program is `open`
    #: in it, it is `locked`, it has `files` or `commits`, or it could not be read (`unread`).
    #: Empty: nothing would be lost.
    why: str
    #: The name of the program that is open.
    by: str
    #: The session that worked there last.
    provider: str = ""
    session: str = ""
    #: The room it takes for itself. None: not measured yet.
    size: int | None = None
    #: It is being put away, or why that failed.
    is_leaving: bool = False
    problem: str = ""


class Trees(Record):
    at: str | None = None
    problem: str = ""
    trees: tuple[Tree, ...] = ()


class _Kept:
    def __init__(self) -> None:
        self.at: str | None = None
        self.problem = ""
        self.told: list[dict[str, Any]] = []
        #: The size of each folder, and when it was measured.
        self.sizes: dict[str, list[float]] = {}
        self.leaving: set[str] = set()
        self.failed: dict[str, str] = {}
        #: What went while a machine was asked, which its answer may still have.
        self.gone: set[str] = set()
        self.asked = float("-inf")
        self.is_asking = self.is_measuring = False


class Worktrees:
    """Tells at once what it knew, and asks the machine meanwhile. Sizes come after the rest."""

    def __init__(self, machines: Sequence[str], sessions: Sessions) -> None:
        self._sessions = sessions
        self._kept = {id_: _Kept() for id_ in machines}
        self._lock = threading.Lock()
        # One may measure while another looks and a third removes.
        self._pool = ThreadPoolExecutor(max_workers=3 * max(1, len(self._kept)))

    def remember(self) -> Any:
        return {
            id_: {"at": kept.at, "told": kept.told, "sizes": kept.sizes}
            for id_, kept in self._kept.items()
            if kept.at
        }

    def restore(self, told: Any) -> None:
        for id_ in self._kept.keys() & told.keys():
            kept, was = self._kept[id_], told[id_]
            kept.at, kept.told, kept.sizes = was["at"], was["told"], was["sizes"]

    def of(self, id_: str) -> Trees:
        kept = self._find(id_)
        with self._lock:
            is_due = not kept.is_asking and time.monotonic() - kept.asked > _FRESH
            if is_due:
                kept.is_asking = True
        if is_due:
            self._pool.submit(self._look, id_, kept)
        return Trees(at=kept.at, problem=kept.problem, trees=self._shown(id_, kept))

    def put_away(self, id_: str, folders: Sequence[str]) -> list[str]:
        """Remove them, one after the other, behind this. Gives what is about to go."""
        kept = self._find(id_)
        known = {each.folder: each for each in self._shown(id_, kept)}
        heads = {each["folder"]: each["head"] for each in kept.told}
        with self._lock:
            going = [known.get(folder) for folder in dict.fromkeys(folders)]
            if None in going:
                raise ConfigError("there is no such worktree")
            if any(each.why or each.folder in kept.leaving for each in going if each):
                raise ConfigError("this worktree cannot be put away now")
            names = [each.folder for each in going if each]
            kept.leaving.update(names)
            for name in names:
                kept.failed.pop(name, None)
        self._pool.submit(self._remove, id_, kept, names)
        return [f"{each.folder} {each.branch} {heads[each.folder]}" for each in going if each]

    def _shown(self, id_: str, kept: _Kept) -> tuple[Tree, ...]:
        told, sizes = list(kept.told), dict(kept.sizes)
        places = sorted((each["folder"] for each in told), key=len, reverse=True)
        last: dict[str, dict[str, Any]] = {}
        busy = set()
        for each in self._sessions.listed(id_):
            at = each["folder"]
            # A worktree may lie in another one.
            place = next((p for p in places if at == p or at.startswith(p + "/")), None)
            if place is None:
                continue
            if each["is_running"] or each["is_elsewhere"]:
                busy.add(place)
            if not each["is_archived"] and (
                place not in last or each["updated"] > last[place]["updated"]
            ):
                last[place] = each
        found = []
        for each in told:
            folder, by = each["folder"], last.get(each["folder"])
            is_busy = folder in busy and not each["is_main"]
            found.append(
                Tree(
                    **{name: each[name] for name in (*_TOLD, *_STATE)}
                    | ({"why": "session"} if is_busy else {}),
                    provider=by["provider"] if by else "",
                    session=by["id"] if by else "",
                    size=int(sizes[folder][0]) if folder in sizes else None,
                    is_leaving=folder in kept.leaving,
                    problem=kept.failed.get(folder, ""),
                )
            )
        return tuple(found)

    def _look(self, id_: str, kept: _Kept) -> None:
        try:
            kept.gone = set()
            told = self._sessions.ask(id_, "trees")["trees"]
            kept.told = [each for each in told if each["folder"] not in kept.gone]
            kept.at = dt.datetime.now(dt.UTC).isoformat(timespec="seconds")
            kept.problem = ""
            if not kept.is_measuring:
                kept.is_measuring = True
                self._pool.submit(self._measure, id_, kept)
        except (ConfigError, OSError) as error:
            kept.problem = str(error)
        finally:
            kept.asked, kept.is_asking = time.monotonic(), False

    def _measure(self, id_: str, kept: _Kept) -> None:
        try:
            self._measure_all(id_, kept)
        except (ConfigError, OSError) as error:
            _log.warning("the worktrees of %s are not measured: %s", id_, error)
        finally:
            kept.is_measuring = False

    def _measure_all(self, id_: str, kept: _Kept) -> None:
        there = {each["folder"] for each in kept.told}
        kept.sizes = {folder: size for folder, size in kept.sizes.items() if folder in there}
        old = time.time() - _MEASURED
        # First what can go, and last what stays in any case.
        order = sorted(kept.told, key=lambda each: (each["is_main"], bool(each["why"])))
        open_ = [f for each in order if kept.sizes.get(f := each["folder"], [0, 0])[1] < old]
        while open_:
            sizes = self._sessions.ask(id_, "sizes", folders=open_)["sizes"]
            now = time.time()
            kept.sizes = kept.sizes | {folder: [size, now] for folder, size in sizes.items()}
            open_ = open_[max(1, len(sizes)) :]

    def _remove(self, id_: str, kept: _Kept, names: list[str]) -> None:
        for name in names:
            # Each by itself, so that it is gone from the list as soon as it is gone.
            try:
                told = self._sessions.ask(id_, "put_away", folders=[name])
                if why := told["kept"].get(name):
                    self._changed(kept, name, why)
                else:
                    self._changed(kept, name, "gone")
            except (ConfigError, OSError) as error:
                kept.failed[name] = str(error)
            finally:
                kept.leaving.discard(name)
        kept.asked = float("-inf")
        self._sessions.forget(id_)

    def _changed(self, kept: _Kept, name: str, why: str) -> None:
        """It was not as it had been told. Where git itself refused, its words are passed on."""
        if why == "gone":
            kept.gone.add(name)
            kept.told = [each for each in kept.told if each["folder"] != name]
        elif " " in why:
            kept.failed[name] = why
        else:
            kept.told = [
                each | {"why": why} if each["folder"] == name else each for each in kept.told
            ]

    def _find(self, id_: str) -> _Kept:
        if id_ not in self._kept:
            raise ConfigError("there is no such machine")
        return self._kept[id_]
