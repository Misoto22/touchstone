"""What tokens would cost at the API of a model's maker."""

import tomllib
from dataclasses import dataclass
from functools import cache
from importlib.resources import files


@dataclass(frozen=True, slots=True)
class Tokens:
    #: Input that no cache had.
    fresh: int = 0
    cached: int = 0
    #: Written to the cache for minutes, and for an hour.
    written: int = 0
    kept: int = 0
    out: int = 0

    @property
    def all_in(self) -> int:
        return self.fresh + self.cached + self.written + self.kept


@cache
def _listed() -> dict[str, list[float]]:
    return tomllib.loads(_text())["models"]


@cache
def as_of() -> str:
    return tomllib.loads(_text())["as_of"]


def _text() -> str:
    return files("touchstone").joinpath("prices.toml").read_text(encoding="utf-8")


def cost(model: str, used: Tokens) -> float | None:
    """In dollars. Nothing where the price is not known, which is not the same as free."""
    known = [name for name in _listed() if model == name or model.startswith(f"{name}-")]
    if not known:
        return None
    prices = _listed()[max(known, key=len)]
    counts = (used.fresh, used.cached, used.written, used.kept, used.out)
    return sum(price * count for price, count in zip(prices, counts, strict=True)) / 1e6
