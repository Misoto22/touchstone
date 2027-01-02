"""The workflows a picture is made with: graphs as ComfyUI exports them for its API, with holes.

Some for models that many have are in `workflows/`. The owner puts others into
`~/.config/touchstone/workflows/`, as ComfyUI saves them with *Export (API)*. In the text of one
goes `{{words}}`, where what is asked for belongs, and nothing else is needed: the size, the seed
and the picture to begin with are found by what the nodes call them. `{{file: krea2 turbo}}` stands
for the file there that has all of these parts in its name, whatever form its numbers are in.
"""

import copy
import json
import math
import re
from collections.abc import Callable, Iterable
from dataclasses import dataclass
from importlib.resources import files
from typing import Any

from touchstone.config import ConfigError
from touchstone.machine import settings_directory
from touchstone.studios.kinds import SIZES, Shape

Graph = dict[str, dict[str, Any]]
#: What can be chosen for an input of a kind of node, or nothing where it is no choice.
Choices = Callable[[str, str], tuple[str, ...] | None]

_WORDS, _PICTURE = "{{words}}", "{{picture}}"
_FILE = re.compile(r"^\{\{file:\s*(.+?)\s*\}\}$")
_MODELS = re.compile(r"\.(safetensors|gguf|sft|ckpt|pt|pth|bin)$", re.IGNORECASE)
#: The inputs that name a whole model.
LOADERS = ("unet_name", "ckpt_name", "model_name")
_SEEDS = ("seed", "noise_seed")
#: What a picture to begin with is read by.
_READS = ("LoadImage", "LoadImageMask")
#: Sizes are whole numbers of these.
_STEP = 32


class Missing(ConfigError):
    """It cannot be used there. The message says what is not there."""


@dataclass(frozen=True, slots=True)
class Template:
    name: str
    graph: Graph

    @property
    def edits(self) -> bool:
        return any(each.get("class_type") == "LoadImage" for each in self.graph.values())

    def fitted(self, choices: Choices) -> Template:
        """With the files of one ComfyUI in it. Raises `Missing`."""
        graph = copy.deepcopy(self.graph)
        for each in graph.values():
            kind = each["class_type"]
            for name, value in each["inputs"].items():
                if not isinstance(value, str) or kind in _READS:
                    continue
                parts = _FILE.match(value)
                if parts is None and not _MODELS.search(value):
                    continue
                each["inputs"][name] = _file(parts[1] if parts else value, choices(kind, name))
        return Template(self.name, graph)

    def model(self) -> str:
        """The file of the model that draws."""
        return next(
            (
                each["inputs"][name]
                for each in self.graph.values()
                for name in LOADERS
                if isinstance(each["inputs"].get(name), str)
            ),
            "",
        )

    def filled(self, words: str, seed: int, size: tuple[int, int] | None, picture: str) -> Graph:
        """Ready to be sent."""
        graph = copy.deepcopy(self.graph)
        for each in graph.values():
            inputs = each["inputs"]
            for name, value in inputs.items():
                if isinstance(value, str) and _WORDS in value:
                    inputs[name] = value.replace(_WORDS, words)
            if picture and each["class_type"] == "LoadImage":
                inputs["image"] = picture
            if size and _is_number(inputs.get("width")) and _is_number(inputs.get("height")):
                inputs["width"], inputs["height"] = _like(size, inputs["width"] * inputs["height"])
        return seeded(graph, seed)


def seeded(graph: Graph, seed: int) -> Graph:
    """The same graph, drawn from another number."""
    graph = copy.deepcopy(graph)
    for each in graph.values():
        for name in _SEEDS:
            if _is_number(each.get("inputs", {}).get(name)):
                each["inputs"][name] = seed
    return graph


def seed_of(graph: Graph) -> str:
    return next(
        (
            str(each["inputs"][name])
            for each in graph.values()
            for name in _SEEDS
            if _is_number(each.get("inputs", {}).get(name))
        ),
        "",
    )


def templates() -> tuple[Template, ...]:
    """Those of the owner come first."""
    own = settings_directory() / "workflows"
    given = sorted(own.glob("*.json")) if own.is_dir() else ()
    ours = sorted(
        (each for each in files(__package__).joinpath("workflows").iterdir()),
        key=lambda each: each.name,
    )
    found = (
        _read(each.name.removesuffix(".json"), each.read_text("utf-8")) for each in (*given, *ours)
    )
    return tuple(each for each in found if each)


def _read(name: str, text: str) -> Template | None:
    """Nothing where it is no workflow that words go into."""
    try:
        graph = json.loads(text)
    except ValueError:
        return None
    if not isinstance(graph, dict) or _WORDS not in text:
        return None
    nodes = {
        id_: {"class_type": each["class_type"], "inputs": dict(each["inputs"])}
        for id_, each in graph.items()
        if isinstance(each, dict)
        and isinstance(each.get("class_type"), str)
        and isinstance(each.get("inputs"), dict)
    }
    return Template(name, nodes) if nodes else None


def size_for(shape: Shape | None, start: tuple[int, int] | None) -> tuple[int, int] | None:
    """What is asked for, or else the shape of what it begins with."""
    if shape:
        return SIZES[shape]
    return start if start and all(start) else None


def _like(size: tuple[int, int], area: int) -> tuple[int, int]:
    """That shape, with as many pixels as the workflow was made for."""
    width, height = size
    if abs(width * height - area) < area * 0.05 and not (width % _STEP or height % _STEP):
        return size
    share = math.sqrt(area / (width * height))
    return (
        max(round(width * share / _STEP), 8) * _STEP,
        max(round(height * share / _STEP), 8) * _STEP,
    )


def _file(wanted: str, there: Iterable[str] | None) -> str:
    """The one of that name, or the shortest that has all of its parts."""
    there = tuple(there or ())
    if wanted in there:
        return wanted
    parts = _parts(wanted)
    found = [each for each in there if parts and parts <= _parts(each)]
    if not found:
        raise Missing(f"{wanted} is not there")
    return min(found, key=lambda each: (len(_parts(each)), each))


def _parts(name: str) -> frozenset[str]:
    plain = _MODELS.sub("", name.replace("\\", "/").rpartition("/")[2]).casefold()
    return frozenset(each for each in re.split(r"[^a-z0-9.]+", plain) if each)


def _is_number(value: Any) -> bool:
    return isinstance(value, int) and not isinstance(value, bool)
