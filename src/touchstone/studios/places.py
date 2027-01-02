"""All places where pictures are made, in one: the machines of the owner, and the providers."""

from collections.abc import Callable, Mapping
from pathlib import Path
from typing import Any, Literal
from urllib.parse import urlsplit

from touchstone.config import ConfigError
from touchstone.control.bridges import Bridge, is_own
from touchstone.control.local import Local
from touchstone.control.settings import Machine
from touchstone.records import Record
from touchstone.studios import gateway
from touchstone.studios.antigravity import Antigravity
from touchstone.studios.cloud import Cloud
from touchstone.studios.comfy import Comfy
from touchstone.studios.fal import Fal
from touchstone.studios.gateway import Gateway
from touchstone.studios.keys import Keys
from touchstone.studios.kinds import File, Model, Studio, Wish, now, whole
from touchstone.studios.shelf import Shelf


class Setup(Record):
    """A provider as it is set up, without its key."""

    id: str
    name: str
    #: What it takes to use it.
    wants: Literal["nothing", "key", "address"]
    is_set: bool
    address: str = ""
    problem: str = ""
    #: How many models it has for pictures, and the language models.
    draws: int = 0
    talkers: tuple[str, ...] = ()
    #: Dollars of this month that went there from here.
    spent: float = 0


class Given(Record):
    """What the owner enters for one."""

    key: str
    address: str = ""


class Again(Record):
    #: From the same seed.
    same: bool = False
    agreed: bool = False
    cost: float | None = None


class Places:
    def __init__(
        self,
        machines: Mapping[str, Machine],
        local: Local,
        bridge: Callable[[str, int, int], list[str]],
        folder: Path,
        keys: Keys,
    ) -> None:
        self._machines, self._local, self._keys = machines, local, keys
        self._bridge = bridge
        self._bridges: dict[tuple[str, int], Bridge] = {}
        self._shelf = Shelf(folder)
        self._comfies = {
            id_: Comfy(id_, each.name, lambda id_=id_: self._address(id_), self._shelf)
            for id_, each in machines.items()
        }
        self._fal, self._gateway = Fal(self._shelf, keys), Gateway(self._shelf, keys)
        self._clouds: dict[str, Cloud] = {
            each.id: each for each in (self._fal, self._gateway, Antigravity(self._shelf))
        }

    def remember(self) -> Any:
        return {id_: each.remember() for id_, each in {**self._comfies, **self._clouds}.items()}

    def restore(self, told: Any) -> None:
        for id_, each in {**self._comfies, **self._clouds}.items():
            if id_ in told:
                each.restore(told[id_])

    def told(self) -> tuple[Studio, ...]:
        """Those of the owner first. A provider that is not set up is none yet."""
        self._local.told()
        clouds = [
            each for each in self._clouds.values() if each.is_there() and not each.needs_key()
        ]
        return tuple(
            each.told()
            for each in (*(self._comfies[id_] for id_ in self._comfies if self._has(id_)), *clouds)
        )

    def made(self) -> list[dict[str, Any]]:
        return self._shelf.made()

    def draw(self, studio: str, wish: Wish, sent: Callable[[str], Path]) -> tuple[str, ...]:
        maker = self._maker(studio)
        _agreed(self._model(studio, wish.model), wish.number, wish.agreed, wish.cost)
        start: File | None = None
        if wish.begin:
            start = self.file(wish.begin.studio, wish.begin.work, wish.begin.number)
        elif wish.file:
            start = self._shelf.read(sent(wish.file))
        if start and not start[1].startswith("image/"):
            raise ConfigError("it can only begin with a picture")
        return maker.draw(wish, start)

    def again(self, studio: str, work: str, wish: Again) -> tuple[str, ...]:
        maker = self._maker(studio)
        if isinstance(maker, Cloud):
            found = self._shelf.find(studio, work)
            if found is None:
                raise ConfigError("there is no such picture")
            _agreed(maker.model(found[0].of), 1, wish.agreed, wish.cost)
        return maker.again(work, same=wish.same)

    def stop(self, studio: str, work: str) -> None:
        self._maker(studio).stop(work)

    def front(self, studio: str, work: str) -> None:
        self._maker(studio).front(work)

    def look(self, studio: str, work: str) -> File:
        return self._maker(studio).look(work)

    def file(self, studio: str, work: str, number: int) -> File:
        return self._maker(studio).file(work, number)

    def small(self, studio: str, work: str, number: int) -> File:
        return self._maker(studio).small(work, number)

    # How the providers are set up.

    def setups(self) -> tuple[Setup, ...]:
        month = now()[:7]
        found = []
        for each in self._clouds.values():
            if not each.is_there():
                continue
            told = each.told()
            wants = {"litellm": "address", "fal": "key"}.get(each.provider, "nothing")
            found.append(
                Setup(
                    id=each.provider,
                    name=each.name,
                    wants=wants,
                    is_set=not told.needs_key,
                    address=self._keys.address(each.provider),
                    problem=told.problem,
                    draws=len(told.models),
                    talkers=each.talkers if each is self._gateway and not told.needs_key else (),
                    spent=self._shelf.spent(each.provider, month),
                )
            )
        return tuple(found)

    def set_up(self, provider: str, given: Given) -> None:
        """Only with a key that is accepted there."""
        key = given.key.strip()
        if provider == "fal":
            self._fal.check(key)
        elif provider == "litellm":
            address = gateway.plain(given.address)
            self._gateway.check(address, key)
            self._keys.place(provider, address)
        else:
            raise ConfigError("there is nothing to enter for it")
        self._keys.put(provider, key)
        self._clouds[f"@{provider}"].forget()

    def take_away(self, provider: str) -> None:
        if provider not in ("fal", "litellm"):
            raise ConfigError("there is nothing to take away from it")
        self._keys.remove(provider)
        self._clouds[f"@{provider}"].forget()

    def _maker(self, studio: str) -> Comfy | Cloud:
        found = self._clouds.get(studio) or self._comfies.get(studio)
        if found is None:
            raise ConfigError("nothing makes pictures there")
        return found

    def _model(self, studio: str, model: str) -> Model:
        found = self._clouds.get(studio)
        # What a machine of the owner makes costs nothing, and it says itself what it has.
        return found.model(model) if found else Model(id=model, name=model, use="image")

    def _has(self, id_: str) -> bool:
        return bool(self._machines[id_].pictures or self._local.comfy(id_))

    def _address(self, id_: str) -> str:
        """Where ComfyUI of a machine answers, as this one reaches it. Raises `OSError`."""
        url = (self._machines[id_].pictures or self._local.comfy(id_)).rstrip("/")
        if not url:
            raise OSError("there is no ComfyUI")
        if not self._machines[id_].host or not is_own(url):
            return url
        port = urlsplit(url).port or 80
        bridge = self._bridges.setdefault(
            (id_, port), Bridge(lambda here: self._bridge(id_, here, port))
        )
        return f"http://127.0.0.1:{bridge.port()}"


def _agreed(model: Model, number: int, agreed: bool, cost: float | None) -> None:
    """Nothing is made for money that its owner has not seen."""
    if model.price.way == "free":
        return
    if not agreed:
        raise ConfigError("it costs something, and nobody agreed to that")
    now_ = whole(model.price, number) if model.price.way == "paid" else None
    is_same = now_ == cost if None in (now_, cost) else abs(now_ - cost) < 1e-6
    if not is_same:
        raise ConfigError("the price has changed; look at it again")
