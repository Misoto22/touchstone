"""Pictures and films made at fal.ai, which has the models of many and takes money for each.

It has a queue of its own. A request goes in there at once, and is found again after a restart.
"""

import base64
import threading
import time
from typing import Any
from urllib.parse import urlencode

from touchstone.config import ConfigError
from touchstone.studios.asking import ask, fetch
from touchstone.studios.cloud import Cloud, Stopped
from touchstone.studios.keys import Keys
from touchstone.studios.kinds import File, Model, Price, Shape, Use, Wish, Work
from touchstone.studios.shelf import Shelf

_KINDS: tuple[tuple[str, Use], ...] = (
    ("text-to-image", "image"),
    ("image-to-image", "image"),
    ("text-to-video", "video"),
    ("image-to-video", "video"),
)
#: Below a million pixels, which is what one of their megapixels is.
_SIZES: dict[Shape, tuple[int, int]] = {
    "1:1": (992, 992),
    "3:2": (1200, 800),
    "2:3": (800, 1200),
    "16:9": (1280, 720),
    "9:16": (720, 1280),
}
_PICTURES = ("image_url", "start_image_url", "image_urls")
#: Seconds between two looks at a work, and after which nobody waits for it any more.
_APART, _LONGEST = 1.5, 3600


class Fal(Cloud):
    provider, name = "fal", "fal.ai"
    at_once = 16

    def __init__(
        self,
        shelf: Shelf,
        keys: Keys,
        queue: str = "https://queue.fal.run",
        platform: str = "https://api.fal.ai/v1",
    ) -> None:
        self._keys, self._queue, self._platform = keys, queue, platform
        #: By model: the names of its inputs.
        self._inputs: dict[str, frozenset[str]] = {}
        super().__init__(shelf)

    def is_there(self) -> bool:
        return True

    def needs_key(self) -> bool:
        return not self._keys.of(self.provider)

    def check(self, key: str) -> None:
        """Whether it knows the key. To ask what something costs is free."""
        asked = urlencode({"endpoint_id": "fal-ai/flux/schnell"})
        ask(f"{self._platform}/models/pricing?{asked}", name=self.name, key=f"Key {key}")

    def find_models(self) -> tuple[Model, ...]:
        found: dict[str, Model] = {}
        seconds: dict[str, float] = {}
        for kind, use in _KINDS:
            query = {
                "category": kind,
                "status": "active",
                "sort": "relevant",
                "limit": 10,
                "expand": "openapi-3.0",
            }
            told = ask(
                f"{self._platform}/models?{urlencode(query)}", name=self.name, key=self._key()
            )
            for each in told["models"]:
                id_, given = each["endpoint_id"], _given(each.get("openapi") or {})
                inputs = given.get("properties", {})
                needs = set(given.get("required") or ())
                if (
                    each["metadata"]["category"] != kind
                    or "prompt" not in inputs
                    or needs - {"prompt", *_PICTURES}
                ):
                    continue
                takes = any(name in inputs for name in _PICTURES)
                self._inputs[id_] = frozenset(inputs)
                seconds[id_] = _number(inputs.get("duration", {}).get("default"))
                found[id_] = Model(
                    id=id_,
                    name=each["metadata"]["display_name"].strip(),
                    use=use,
                    writes=kind.startswith("text-"),
                    edits=takes and kind.startswith("image-"),
                    shapes=_shapes(inputs),
                    seeds="seed" in inputs,
                    price=Price(way="paid"),
                    problem=""
                    if takes or kind.startswith("text-")
                    else "it needs more than a picture",
                )
        return tuple(self._priced(found, seconds).values())

    def _priced(self, models: dict[str, Model], seconds: dict[str, float]) -> dict[str, Model]:
        if not models:
            return models
        asked = urlencode([("endpoint_id", each) for each in models])
        told = ask(f"{self._platform}/models/pricing?{asked}", name=self.name, key=self._key())
        for each in told["prices"]:
            id_ = each["endpoint_id"]
            if id_ in models and each["currency"] == "USD":
                price = _price(float(each["unit_price"]), each["unit"], seconds.get(id_, 0))
                models[id_] = models[id_].model_copy(update={"price": price})
        return models

    def send(self, work: str, wish: Wish, start: File | None) -> dict[str, Any]:
        if wish.model not in self._inputs:
            self._models = self.find_models()
        names = self._inputs.get(wish.model, frozenset())
        body: dict[str, Any] = {"prompt": wish.words}
        if wish.shape and "image_size" in names:
            width, height = _SIZES[wish.shape]
            body["image_size"] = {"width": width, "height": height}
        elif wish.shape and "aspect_ratio" in names:
            body["aspect_ratio"] = wish.shape
        if "num_images" in names:
            body["num_images"] = 1
        if wish.seed is not None and "seed" in names:
            # Theirs are smaller than ours.
            body["seed"] = wish.seed % 2**31
        if start:
            data = f"data:{start[1]};base64,{base64.b64encode(start[0]).decode()}"
            name = next(each for each in _PICTURES if each in names)
            body[name] = [data] if name == "image_urls" else data
        told = ask(f"{self._queue}/{wish.model}", name=self.name, key=self._key(), body=body)
        urls = {name: told[f"{name}_url"] for name in ("status", "response", "cancel")}
        if not all(each.startswith(f"{self._queue}/") for each in urls.values()):
            # The key goes along to these.
            raise ConfigError("fal.ai leads to a place that is not its own")
        return urls

    def wait(self, work: Work, kept: dict[str, Any], stop: threading.Event) -> list[File]:
        is_running, until = False, time.monotonic() + _LONGEST
        while True:
            told = ask(kept["status"], name=self.name, key=self._key())
            if told["status"] == "COMPLETED":
                break
            if told["status"] == "IN_PROGRESS" and not is_running:
                is_running = True
                self.started(work, kept)
            if time.monotonic() > until:
                raise ConfigError("fal.ai did not finish it")
            if stop.wait(_APART):
                try:
                    ask(kept["cancel"], name=self.name, key=self._key(), body={}, method="PUT")
                except ConfigError:
                    # It is done already, and then it is worth having.
                    stop.clear()
                    continue
                raise Stopped
        if told.get("error"):
            raise ConfigError(str(told["error"]))
        answer = ask(kept["response"], name=self.name, key=self._key())
        return [fetch(each, self.name) for each in _files(answer)]

    def _key(self) -> str:
        return f"Key {self._keys.of(self.provider)}"


def _given(api: dict[str, Any]) -> dict[str, Any]:
    """What a model is asked with."""
    schemas = api.get("components", {}).get("schemas", {})
    for path in api.get("paths", {}).values():
        if "post" in path:
            body = path["post"]["requestBody"]["content"]["application/json"]["schema"]
            return schemas.get(body.get("$ref", "").rpartition("/")[2], body)
    return {}


def _shapes(inputs: dict[str, Any]) -> tuple[Shape, ...]:
    if "image_size" in inputs:
        return tuple(_SIZES)
    ratio = inputs.get("aspect_ratio", {})
    choices = [*ratio.get("enum", ()), *(
        one for each in ratio.get("anyOf", ()) for one in each.get("enum", ())
    )]  # fmt: skip
    return tuple(each for each in _SIZES if each in choices)


def _number(value: Any) -> float:
    """Seconds, which some give as `8s`."""
    try:
        return float(str(value).removesuffix("s"))
    except ValueError:
        return 0


def _price(amount: float, unit: str, seconds: float) -> Price:
    plain = unit.strip().casefold().removesuffix("s")
    each = None
    if plain in ("image", "megapixel", "video", "generation", "request"):
        each = amount
    elif plain == "second" and seconds:
        each = round(amount * seconds, 6)
    return Price(way="paid", amount=amount, unit=unit, each=each)


def _files(answer: dict[str, Any]) -> list[str]:
    found = [answer.get(name) for name in ("image", "video")]
    found += [one for name in ("images", "videos") for one in answer.get(name) or ()]
    return [each["url"] for each in found if isinstance(each, dict) and each.get("url")]
