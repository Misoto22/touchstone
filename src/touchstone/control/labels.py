"""What the owner calls a session, and which ones they keep at the top.

The records belong to Claude Code and Codex, so nothing of this is written into them.
"""

import threading
from pathlib import Path
from typing import Annotated, Any

from pydantic import StringConstraints, TypeAdapter

from touchstone.machine import states_directory
from touchstone.records import Record

_KEPT = "session-labels.json"


class Label(Record):
    #: Empty: what the program calls it.
    label: Annotated[str, StringConstraints(strip_whitespace=True, max_length=120)] = ""
    is_pinned: bool = False
    #: Empty: what its name says, or what it was taken for.
    category: Annotated[str, StringConstraints(strip_whitespace=True, max_length=20)] = ""


_LABELS = TypeAdapter(dict[str, Label])


class Labels:
    def __init__(self) -> None:
        self._lock = threading.Lock()

    def put(self, machine: str, provider: str, session: str, label: Label) -> None:
        with self._lock:
            labels = self.all()
            if label == Label():
                labels.pop(_key(machine, provider, session), None)
            else:
                labels[_key(machine, provider, session)] = label
            path = _path()
            path.parent.mkdir(parents=True, exist_ok=True)
            fresh = path.with_suffix(".new")
            fresh.write_bytes(_LABELS.dump_json(labels, indent=2))
            fresh.replace(path)

    def of(self, machine: str, provider: str, session: str) -> Label:
        return self.all().get(_key(machine, provider, session), Label())

    def all(self) -> dict[str, Label]:
        try:
            return _LABELS.validate_json(_path().read_bytes())
        except FileNotFoundError:
            return {}


def labelled(labels: dict[str, Label], session: dict[str, Any]) -> dict[str, Any]:
    key = _key(session["machine"], session["provider"], session["id"])
    label = labels.get(key, Label())
    return label.model_dump(exclude={"category"}) | {"own_category": label.category}


def _key(machine: str, provider: str, session: str) -> str:
    return f"{machine} {provider} {session}"


def _path() -> Path:
    return states_directory() / _KEPT
