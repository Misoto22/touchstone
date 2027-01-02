"""Which project an app in a store or a website belongs to, where the owner said so."""

import json
import threading
from typing import Annotated, Literal

from pydantic import Field, StringConstraints

from touchstone.machine import states_directory
from touchstone.records import Record, Text

Kind = Literal["app", "site"]
_KEPT = "links.json"
_LOCK = threading.Lock()


class Link(Record):
    kind: Kind
    #: The bundle identifier of an app, or the host of a website.
    id: Annotated[str, StringConstraints(pattern=r"^[\w.-]{1,200}$")]
    #: Empty: found by itself again. `-`: it belongs to none and is not shown.
    project: Annotated[str, StringConstraints(max_length=200)] = ""


class Links(Record):
    app: dict[Text, str] = Field(default_factory=dict)
    site: dict[Text, str] = Field(default_factory=dict)


def read() -> Links:
    try:
        text = (states_directory() / _KEPT).read_text(encoding="utf-8")
    except FileNotFoundError:
        return Links()
    return Links.model_validate_json(text)


def link(wish: Link) -> None:
    with _LOCK:
        kept = read().model_dump()
        if wish.project:
            kept[wish.kind][wish.id] = wish.project
        else:
            kept[wish.kind].pop(wish.id, None)
        path = states_directory() / _KEPT
        path.parent.mkdir(parents=True, exist_ok=True)
        fresh = path.with_suffix(".new")
        fresh.write_text(json.dumps(kept, indent=2), encoding="utf-8")
        fresh.replace(path)
