"""Picture models behind a LiteLLM gateway of the owner: one address and key for many providers."""

import base64
import ipaddress
import re
import threading
from typing import Any
from urllib.parse import urlsplit

from touchstone.config import ConfigError
from touchstone.studios.asking import ask, fetch
from touchstone.studios.cloud import Cloud
from touchstone.studios.keys import Keys
from touchstone.studios.kinds import SIZES, File, Model, Price, Wish, Work
from touchstone.studios.shelf import Shelf

_ADDRESS = re.compile(r"https?://[\w.-]+(:\d{1,5})?(/[\w./-]*)?")
#: The addresses that Tailscale gives to machines.
_TAILNET = ipaddress.ip_network("100.64.0.0/10")
_PATIENCE = 300


class Gateway(Cloud):
    provider, name = "litellm", "LiteLLM"

    def __init__(self, shelf: Shelf, keys: Keys) -> None:
        self._keys = keys
        #: The language models it has as well.
        self.talkers: tuple[str, ...] = ()
        super().__init__(shelf)

    def is_there(self) -> bool:
        return True

    def needs_key(self) -> bool:
        return not (self._keys.address(self.provider) and self._keys.of(self.provider))

    def check(self, address: str, key: str) -> None:
        self._models_at(address, key)

    def find_models(self) -> tuple[Model, ...]:
        told = self._models_at(self._keys.address(self.provider), self._keys.of(self.provider))
        draws: dict[str, Model] = {}
        talks: list[str] = []
        for each in told:
            name, about = each["model_name"], each.get("model_info") or {}
            if about.get("mode") == "image_generation":
                draws[name] = Model(
                    id=name, name=name, use="image", shapes=tuple(SIZES), price=_price(about)
                )
            elif about.get("mode") in (None, "chat", "responses"):
                talks.append(name)
        self.talkers = tuple(dict.fromkeys(talks))
        return tuple(draws.values())

    def send(self, work: str, wish: Wish, start: File | None) -> dict[str, Any]:
        return {}

    def wait(self, work: Work, kept: dict[str, Any], stop: threading.Event) -> list[File]:
        if kept.get("is_sent"):
            # It was under way when the service ended. To send it again would cost twice.
            raise ConfigError("the service ended while it was made")
        kept |= {"is_sent": True}
        self.started(work, kept)
        wish = Wish.model_validate(kept["wish"])
        body: dict[str, Any] = {"model": wish.model, "prompt": wish.words, "n": 1}
        if wish.shape:
            width, height = SIZES[wish.shape]
            body["size"] = f"{width}x{height}"
        told = ask(
            f"{self._keys.address(self.provider)}/v1/images/generations",
            name=self.name,
            key=f"Bearer {self._keys.of(self.provider)}",
            body=body,
            patience=_PATIENCE,
        )
        return [
            (base64.b64decode(each["b64_json"]), "image/png")
            if each.get("b64_json")
            else fetch(each["url"], self.name)
            for each in told["data"]
        ]

    def stop(self, work: str) -> None:
        found = self._shelf.find(self.id, work)
        if found and found[0].state == "running":
            raise ConfigError("LiteLLM cannot stop what it has begun")
        super().stop(work)

    def _models_at(self, address: str, key: str) -> list[dict[str, Any]]:
        told = ask(f"{address}/v1/model/info", name=self.name, key=f"Bearer {key}")
        if not isinstance(told.get("data"), list):
            raise ConfigError("there is no LiteLLM at this address")
        return told["data"]


def plain(address: str) -> str:
    """An address as it is kept. The key goes there, so not openly through the net of others."""
    address = address.strip().rstrip("/").removesuffix("/v1")
    if not _ADDRESS.fullmatch(address):
        raise ConfigError("this is not an address")
    split = urlsplit(address)
    if split.scheme == "http" and not _is_near(split.hostname or ""):
        raise ConfigError("the key would go there openly; use https")
    return address


def _is_near(host: str) -> bool:
    """Whether only this machine, or one in the owner's own network, has that name."""
    try:
        address = ipaddress.ip_address(host)
    except ValueError:
        return "." not in host or host.endswith((".local", ".ts.net"))
    return address.is_private or address in _TAILNET


def _price(about: dict[str, Any]) -> Price:
    for name in ("output_cost_per_image", "input_cost_per_image"):
        if about.get(name):
            amount = float(about[name])
            return Price(way="paid", amount=amount, unit="image", each=amount)
    return Price(way="paid")
