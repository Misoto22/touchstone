"""The skills that all machines and providers share. They lie in the folder of the owner's settings,
where they can be kept in a repository of their own."""

import shutil
import threading
import time
from pathlib import Path
from typing import Any

from touchstone.config import ConfigError
from touchstone.control import there_lay
from touchstone.control.there import Refused
from touchstone.control.there_kit import head_of
from touchstone.machine import settings_directory, states_directory

_LOCK = threading.Lock()
type Pack = dict[str, list[Any]]
#: What was read of each, with a word of its files that changes when one of them does.
_READ: dict[Path, tuple[int, Pack]] = {}


def folder() -> Path:
    return settings_directory() / "skills"


def _all() -> list[Path]:
    return sorted(path.parent for path in folder().glob("*/SKILL.md"))


def packs() -> dict[str, Pack]:
    return {each.name: _packed(each) for each in _all()}


def told() -> list[dict[str, str]]:
    return [{"name": each.name, "about": head_of(each / "SKILL.md")} for each in _all()]


def put(taken: dict[str, Pack]) -> None:
    """Keeps these from now on. One that is here already is moved aside."""
    with _LOCK:
        for name, pack in taken.items():
            at = folder() / _plain(name)
            if at.is_dir():
                if _packed(at) == pack:
                    continue
                _aside(at)
            at.parent.mkdir(parents=True, exist_ok=True)
            try:
                there_lay.unpacked(pack, at)
            except Refused as error:
                raise ConfigError(str(error)) from None


def remove(names: tuple[str, ...]) -> None:
    with _LOCK:
        for name in names:
            if (at := folder() / _plain(name)).is_dir():
                _aside(at)


def _aside(at: Path) -> None:
    to = states_directory() / "before" / time.strftime("%Y-%m-%d %H%M%S") / "shelf" / at.name
    to.parent.mkdir(parents=True, exist_ok=True)
    shutil.move(at, to)


def _plain(name: str) -> str:
    if not name or name.startswith(".") or "/" in name or "\0" in name:
        raise ConfigError("this is no name of a skill")
    return name


def _packed(at: Path) -> Pack:
    try:
        files = there_lay.files_of(at)
        seen = hash(
            tuple(
                (name, (s := path.stat()).st_mtime_ns, s.st_size, s.st_mode)
                for name, path in files.items()
            )
        )
        if at not in _READ or _READ[at][0] != seen:
            _READ[at] = seen, there_lay.packed(at)
        return _READ[at][1]
    except Refused as error:
        raise ConfigError(str(error)) from None
