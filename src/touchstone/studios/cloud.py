"""What all those have in common that make pictures elsewhere: what was asked of them is kept here.

They have no queue that could be looked at, or show only their own part of it. So a work is written
down when it begins, with what is needed to go on with it after a restart, and its files are kept.
"""

import threading
import time
import uuid
from abc import ABC, abstractmethod
from typing import Any

from touchstone.config import ConfigError
from touchstone.studios import sizes
from touchstone.studios.kinds import File, Model, Studio, Wish, Work, now, whole
from touchstone.studios.shelf import Shelf

#: Works of the past that are told with what goes on now.
_PAST = 12
#: Seconds that a list of models counts, and after which one that failed is asked for again.
_LISTED, _AGAIN = 21_600, 60
#: The number that the picture a work began with has among its files.
_START = 99


class Stopped(Exception):
    """The owner wanted it no more."""


class Cloud(ABC):
    provider: str
    name: str
    #: How many works go on at once.
    at_once = 4

    def __init__(self, shelf: Shelf) -> None:
        self.id = f"@{self.provider}"
        self._shelf = shelf
        self._models: tuple[Model, ...] = ()
        self._problem = ""
        self._listed = float("-inf")
        self._running: set[str] = set()
        self._stops: dict[str, threading.Event] = {}
        self._turns = threading.BoundedSemaphore(self.at_once)
        self._lock = threading.Lock()
        for work, kept in shelf.of(self.id, "running", "waiting"):
            self._begin(work, kept)

    # What each of them does in its own way.

    @abstractmethod
    def needs_key(self) -> bool: ...

    @abstractmethod
    def is_there(self) -> bool:
        """Whether the owner has it at all."""

    @abstractmethod
    def find_models(self) -> tuple[Model, ...]:
        """Asks which models there are. Raises `ConfigError`."""

    @abstractmethod
    def send(self, work: str, wish: Wish, start: File | None) -> dict[str, Any]:
        """Begins with it, and gives what is needed to go on with it after a restart."""

    @abstractmethod
    def wait(self, work: Work, kept: dict[str, Any], stop: threading.Event) -> list[File]:
        """Until it is made. Raises `Stopped` or `ConfigError`."""

    # What is asked of all of them.

    def remember(self) -> Any:
        return [each.model_dump(mode="json") for each in self._models]

    def restore(self, told: Any) -> None:
        self._models = tuple(Model.model_validate(each) for each in told)

    def told(self) -> Studio:
        needs_key = self.needs_key()
        if not needs_key:
            self._list_if_old()
        open_ = [each for each, _ in self._shelf.of(self.id, "running", "waiting")]
        open_.sort(key=lambda each: (each.state != "running", each.at or ""))
        past = [each for each, _ in self._shelf.of(self.id, "done", "failed", most=_PAST)]
        return Studio(
            id=self.id,
            provider=self.provider,
            name=self.name,
            problem="" if needs_key else self._problem,
            needs_key=needs_key,
            works=(*open_, *past),
            models=() if needs_key else self._models,
        )

    def forget(self) -> None:
        """Its key or address is another one now."""
        self._models, self._problem, self._listed = (), "", float("-inf")

    def model(self, id_: str) -> Model:
        found = next((each for each in self._models if each.id == id_), None)
        if found is None:
            raise ConfigError(f"{self.name} has no such model")
        return found

    def draw(self, wish: Wish, start: File | None) -> tuple[str, ...]:
        if self.needs_key():
            raise ConfigError(f"{self.name} needs a key first")
        model = self.model(wish.model)
        if not (model.edits if start else model.writes):
            what = "begin with a picture" if start else "draw without a picture to begin with"
            raise ConfigError(f"{model.name} cannot {what}")
        # One each, so that every picture shows itself as soon as it is there.
        return tuple(self._one(model, wish, number, start) for number in range(wish.number))

    def _one(self, model: Model, wish: Wish, number: int, start: File | None) -> str:
        id_, at = uuid.uuid4().hex, now()
        seed = None if wish.seed is None or not model.seeds else wish.seed + number
        alone = wish.model_copy(update={"number": 1, "seed": seed, "begin": None, "file": ""})
        cost = whole(model.price, 1) if model.price.way == "paid" else None
        if start:
            self._shelf.keep(self.id, id_, _START, start[0])
        # Before it is sent: it may cost something even where no answer comes.
        if cost:
            self._shelf.spend(self.provider, id_, at, cost)
        try:
            kept = self.send(id_, alone, start)
        except ConfigError:
            self._shelf.unspend(id_)
            raise
        work = Work(
            id=id_,
            state="waiting",
            words=wish.words,
            model=model.name,
            of=model.id,
            use=model.use,
            project=wish.project,
            at=at,
            seed="" if seed is None else str(seed),
            edits=start is not None,
            cost=cost,
            repeats=True,
        )
        kept |= {"wish": alone.model_dump(mode="json")}
        self._shelf.put(self.id, (work, kept))
        self._begin(work, kept)
        return id_

    def stop(self, work: str) -> None:
        stop = self._stops.get(work)
        if stop is None:
            raise ConfigError("it is not waiting or running any more")
        stop.set()

    def again(self, work: str, *, same: bool) -> tuple[str, ...]:
        found = self._shelf.find(self.id, work)
        if found is None or "wish" not in found[1]:
            raise ConfigError("nobody knows any more how it was made")
        wish = Wish.model_validate(found[1]["wish"])
        if not same:
            wish = wish.model_copy(update={"seed": None})
        start = self._shelf.whole(self.id, work, _START) if found[0].edits else None
        return self.draw(wish, start)

    def front(self, work: str) -> None:
        raise ConfigError(f"{self.name} takes one after the other")

    def look(self, work: str) -> File:
        raise ConfigError("there is no picture of it yet")

    def file(self, work: str, number: int) -> File:
        found = self._shelf.whole(self.id, work, number)
        if found is None:
            raise ConfigError("there is no such picture")
        return found

    def small(self, work: str, number: int) -> File:
        return self._shelf.small(self.id, work, number)

    # How one goes on.

    def started(self, work: Work, kept: dict[str, Any]) -> None:
        """It is no longer waiting for its turn."""
        self._running.add(work.id)
        self._shelf.put(self.id, (work.model_copy(update={"state": "running"}), kept))

    def _begin(self, work: Work, kept: dict[str, Any]) -> None:
        stop = self._stops[work.id] = threading.Event()
        threading.Thread(
            target=self._go, args=(work, kept, stop), daemon=True, name=self.provider
        ).start()

    def _go(self, work: Work, kept: dict[str, Any], stop: threading.Event) -> None:
        ended: dict[str, Any] = {"state": "failed"}
        try:
            # One that waits for its turn is stopped at once as well.
            while not self._turns.acquire(timeout=0.3):
                if stop.is_set():
                    raise Stopped
            try:
                files = self.wait(work, kept, stop)
            finally:
                self._turns.release()
            if not files:
                raise ConfigError("nothing came of it")
            for number, (data, _) in enumerate(files):
                self._shelf.keep(self.id, work.id, number, data)
            width, height = sizes.size(files[0][0])
            ended = {"state": "done", "files": len(files), "width": width, "height": height}
        except Stopped:
            ended["problem"] = "it was stopped"
            if work.id not in self._running:
                self._shelf.unspend(work.id)
                ended["cost"] = None
        except ConfigError as error:
            ended["problem"] = str(error)[:300]
        except Exception as error:
            # Whatever a provider answers, the work does not stay open for good.
            ended["problem"] = f"{self.name} answered something that is not known here"
            ended["problem"] += f" ({type(error).__name__})"
        finally:
            self._stops.pop(work.id, None)
            self._running.discard(work.id)
            self._shelf.put(self.id, (work.model_copy(update=ended | {"finished": now()}), kept))
        if ended["state"] == "done":
            self._shelf.later(lambda: self.small(work.id, 0))

    def _list_if_old(self) -> None:
        with self._lock:
            lasts = _AGAIN if self._problem else _LISTED
            if time.monotonic() - self._listed < lasts:
                return
            self._listed = time.monotonic()
        threading.Thread(target=self._list, daemon=True, name=self.provider).start()

    def _list(self) -> None:
        try:
            self._models, self._problem = self.find_models(), ""
        except ConfigError as error:
            self._problem = str(error)
        except KeyError, TypeError, ValueError, AttributeError:
            self._problem = f"{self.name} answers something that is not known here"
