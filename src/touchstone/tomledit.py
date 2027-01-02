"""Changing single settings in a TOML file that a person wrote, and nothing else in it.

Comments, order and spacing stay. What comes out is read again and compared with what was
wanted, so a file written in a way this does not know is refused and not damaged.
"""

import copy
import json
import re
import tomllib
from collections.abc import Sequence
from dataclasses import dataclass
from typing import Any

from touchstone.config import ConfigError

_BARE = re.compile(r"^[A-Za-z0-9_-]+$")
_HEADER = re.compile(r"^\s*(\[{1,2})(.+?)\]{1,2}\s*(#.*)?$")
Path = tuple[str, ...]


@dataclass(frozen=True, slots=True)
class _Entry:
    """A key with its value, from one line up to another."""

    path: Path
    start: int
    end: int


@dataclass(frozen=True, slots=True)
class _Table:
    path: Path
    #: The line of its name. The table before any name has none.
    start: int
    end: int


def change(text: str, at: Sequence[str], to: Any) -> str:
    """The file with one setting changed. Nothing in place of a value takes it out."""
    path = tuple(at)
    wanted = tomllib.loads(text)
    before = copy.deepcopy(wanted)
    _put(wanted, path, to)
    if wanted == before:
        return text
    lines = text.splitlines()
    tables, entries = _read(lines)
    fresh = _changed(lines, tables, entries, path, to, wanted)
    done = "\n".join(fresh).strip("\n") + "\n"
    try:
        is_right = _plain(tomllib.loads(done)) == _plain(wanted)
    except tomllib.TOMLDecodeError:
        is_right = False
    if not is_right:
        raise ConfigError(f"{'.'.join(path)} cannot be changed here; change it in the file itself")
    return done


def _changed(
    lines: list[str],
    tables: list[_Table],
    entries: list[_Entry],
    path: Path,
    to: Any,
    wanted: dict[str, Any],
) -> list[str]:
    # The value itself, or the one in braces that it is a part of.
    holder = next((each for each in entries if each.path == path[: len(each.path)]), None)
    if holder:
        whole = _get(wanted, holder.path)
        if whole is None:
            return lines[: holder.start] + lines[holder.end :]
        head = lines[holder.start].partition("=")[0].rstrip()
        note = _note(lines[holder.start : holder.end])
        line = f"{head} = {_value(whole)}" + (f"  {note}" if note else "")
        return [*lines[: holder.start], line, *lines[holder.end :]]
    below = [each for each in tables if each.start >= 0 and each.path[: len(path)] == path]
    if below:
        for table in reversed(below):
            lines = lines[: _above(lines, table.start)] + lines[table.end :]
        return lines if to is None else _added(lines, path, to)
    return lines if to is None else _added(lines, path, to)


def _added(lines: list[str], path: Path, to: Any) -> list[str]:
    """A value goes to the end of its table. Values with names of their own become a table."""
    if isinstance(to, dict) and to:
        plain = {key: each for key, each in to.items() if not isinstance(each, dict)}
        lines = [*lines, "", f"[{_name(path)}]"]
        lines += [f"{_key(key)} = {_value(each)}" for key, each in plain.items()]
        for key, each in to.items():
            if isinstance(each, dict):
                lines = _added(lines, (*path, key), each)
        return lines
    tables, entries = _read(lines)
    *parents, key = path
    line = f"{_key(key)} = {_value(to)}"
    table = next((each for each in tables if each.path == tuple(parents)), None)
    if table is None:
        return [*lines, "", f"[{_name(tuple(parents))}]", line]
    inside = [each.end for each in entries if table.start < each.start < table.end]
    place = max(inside, default=table.start + 1)
    if not inside and table.start < 0:
        # Below what the file says about itself.
        while place < table.end and lines[place].lstrip().startswith("#"):
            place += 1
        return [*lines[:place], line, *([""] if place == table.end else []), *lines[place:]]
    return [*lines[:place], line, *lines[place:]]


def _read(lines: list[str]) -> tuple[list[_Table], list[_Entry]]:
    tables, entries = [], []
    path: Path = ()
    start, at = -1, 0
    while at < len(lines):
        line = lines[at]
        if not line.strip() or line.lstrip().startswith("#"):
            at += 1
        elif found := _HEADER.match(line):
            tables.append(_Table(path, start, at))
            # One of several tables of one name: nothing in it is known by its path.
            path = _path(found[2]) if found[1] == "[" else ("", found[2])
            start, at = at, at + 1
        else:
            end = _end(lines, at)
            entries.append(_Entry((*path, *_keys(lines[at:end])), at, end))
            at = end
    tables.append(_Table(path, start, len(lines)))
    return tables, entries


def _end(lines: list[str], start: int) -> int:
    """Where a value is complete, which may be some lines on."""
    for end in range(start + 1, len(lines) + 1):
        try:
            tomllib.loads("\n".join(lines[start:end]))
        except tomllib.TOMLDecodeError:
            continue
        return end
    raise ConfigError(f"line {start + 1} is not understood; change the file itself")


def _keys(lines: list[str]) -> Path:
    """The names before the equals sign, which may be several with dots between."""
    for place, sign in enumerate(lines[0]):
        if sign != "=":
            continue
        try:
            found = tomllib.loads(f"{lines[0][:place]} = 0")
        except tomllib.TOMLDecodeError:
            continue
        return _only(found)
    raise ConfigError(f"{lines[0]!r} is not understood; change the file itself")


def _path(name: str) -> Path:
    return _only(tomllib.loads(f"{name} = 0"))


def _only(found: dict[str, Any]) -> Path:
    path: list[str] = []
    inside: Any = found
    while isinstance(inside, dict):
        key, inside = next(iter(inside.items()))
        path.append(key)
    return tuple(path)


def _note(lines: list[str]) -> str:
    """The comment behind a value."""
    text = "\n".join(lines)
    for found in re.finditer("#", text):
        try:
            tomllib.loads(text[: found.start()])
        except tomllib.TOMLDecodeError:
            continue
        return text[found.start() :] if "\n" not in text[found.start() :] else ""
    return ""


def _above(lines: list[str], start: int) -> int:
    """With the comment that stands right above a table and is about it."""
    first = start
    while first > 0 and lines[first - 1].lstrip().startswith("#"):
        first -= 1
    # At the top of the file it is about the file.
    return first if first > 0 else start


def _put(tree: dict[str, Any], path: Path, to: Any) -> None:
    *parents, key = path
    inside = tree
    for name in parents:
        if to is None and name not in inside:
            return
        inside = inside.setdefault(name, {})
        if not isinstance(inside, dict):
            raise ConfigError(f"{'.'.join(path)}: {name} is a single value")
    if to is None:
        inside.pop(key, None)
    else:
        inside[key] = to


def _get(tree: dict[str, Any], path: Path) -> Any:
    inside: Any = tree
    for name in path:
        if name not in inside:
            return None
        inside = inside[name]
    return inside


def _plain(tree: Any) -> Any:
    """Without tables that say nothing, which mean the same as none."""
    if not isinstance(tree, dict):
        return tree
    kept = {key: _plain(each) for key, each in tree.items()}
    return {key: each for key, each in kept.items() if each != {}}


def _name(path: Path) -> str:
    return ".".join(_key(each) for each in path)


def _key(name: str) -> str:
    return name if _BARE.match(name) else json.dumps(name, ensure_ascii=False)


def _value(given: Any) -> str:
    if isinstance(given, str):
        # The same signs are escaped as in JSON, and one more.
        return json.dumps(given, ensure_ascii=False).replace("\x7f", "\\u007f")
    if isinstance(given, list | tuple):
        return f"[{', '.join(_value(each) for each in given)}]"
    if isinstance(given, dict):
        inside = ", ".join(f"{_key(key)} = {_value(each)}" for key, each in given.items())
        return f"{{ {inside} }}" if inside else "{}"
    if isinstance(given, bool | int | float):
        return json.dumps(given)
    raise ConfigError(f"{given!r} cannot be written")
