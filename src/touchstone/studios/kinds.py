"""The words in which everything that makes pictures and films is told, wherever it runs."""

import datetime as dt
from typing import Annotated, Literal

from pydantic import Field, StringConstraints

from touchstone.records import Record

Use = Literal["image", "video"]
Shape = Literal["1:1", "3:2", "2:3", "16:9", "9:16"]
#: About a million pixels each, in steps that every model takes.
SIZES: dict[Shape, tuple[int, int]] = {
    "1:1": (1024, 1024),
    "3:2": (1216, 832),
    "2:3": (832, 1216),
    "16:9": (1344, 768),
    "9:16": (768, 1344),
}
#: What one tap may ask for at most.
MOST = 8


class Price(Record):
    """What it costs to make one. `plan` is part of a subscription, so it costs of what is left."""

    way: Literal["free", "plan", "paid"] = "free"
    #: Dollars for one `unit`. Nothing: nobody says it.
    amount: float | None = None
    unit: str = ""
    #: Dollars for one picture or film as it is asked for here, where that can be told before.
    each: float | None = None


class Model(Record):
    """One that makes something. `id` is what it is asked for with."""

    id: str
    name: str
    use: Use
    #: Why it cannot be asked for from here. Empty: it can.
    problem: str = ""
    #: Whether it makes something out of words alone, and out of a picture.
    writes: bool = True
    edits: bool = False
    #: Empty: it chooses the shape itself.
    shapes: tuple[Shape, ...] = ()
    #: Whether the same number gives the same picture again.
    seeds: bool = False
    price: Price = Price()


class Work(Record):
    id: str
    state: Literal["running", "waiting", "done", "failed"]
    #: What was asked for.
    words: str = ""
    model: str = ""
    #: The `id` of that model, where it can be asked again.
    of: str = ""
    use: Use = "image"
    #: Who asked, where the program that did says so.
    project: str = ""
    session: str = ""
    at: str | None = None
    finished: str | None = None
    #: How many files came of it.
    files: int = 0
    #: From 0 to 1, where that is known.
    progress: float | None = None
    #: Counts the pictures of how far it is. 0: there is none.
    look: int = 0
    width: int = 0
    height: int = 0
    #: As text: some are larger than a number that every program can read.
    seed: str = ""
    #: Whether it began with a picture.
    edits: bool = False
    #: Dollars, where it cost something and that is known.
    cost: float | None = None
    #: Why nothing came of it.
    problem: str = ""
    #: Whether it can be asked for again as it was.
    repeats: bool = False


class Memory(Record):
    """Bytes of the graphics card."""

    total: float
    free: float


class Studio(Record):
    #: A machine for ComfyUI there, and `@` with the provider for one in the cloud.
    id: str
    #: Which provider it belongs to.
    provider: str
    name: str
    #: Empty: it answers.
    problem: str = ""
    #: Whether it waits for a key before it can do anything.
    needs_key: bool = False
    memory: Memory | None = None
    works: tuple[Work, ...] = ()
    models: tuple[Model, ...] = ()


class Begin(Record):
    """One that was made before, to begin with."""

    studio: str
    work: str
    number: Annotated[int, Field(ge=0, le=99)] = 0


class Wish(Record):
    model: Annotated[str, StringConstraints(min_length=1, max_length=300)]
    words: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=6000)]
    shape: Shape | None = None
    number: Annotated[int, Field(ge=1, le=MOST)] = 1
    #: Nothing: each gets one of its own.
    seed: Annotated[int, Field(ge=0, lt=2**64)] | None = None
    #: What to begin with: one that is there, or a file that was sent along.
    begin: Begin | None = None
    file: Annotated[str, StringConstraints(max_length=64)] = ""
    project: Annotated[str, StringConstraints(max_length=200)] = ""
    #: The owner has seen what it costs, or that nobody knows, and wants it all the same.
    agreed: bool = False
    #: The dollars they have seen for all of it. Nothing: that it is not known.
    cost: Annotated[float, Field(ge=0)] | None = None


#: A file, and what kind it is.
File = tuple[bytes, str]


def now() -> str:
    return dt.datetime.now(dt.UTC).isoformat(timespec="milliseconds")


def whole(price: Price, number: int) -> float | None:
    """Dollars for so many of them, or nothing where that is not known."""
    return None if price.each is None else round(price.each * number, 6)
