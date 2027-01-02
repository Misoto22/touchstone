"""The cases, shipped as data.

Adding the next real failure is a file, and a reader can judge the expected
answer without reading any code. A review case is a change and the verdict the
brief demands. A repair case is a small repository, with a planted defect and a
hidden test that shows it, or with nothing wrong.
"""

import tomllib
from collections.abc import Callable, Iterator
from importlib.resources import files
from pathlib import PurePosixPath
from typing import Any, Literal

from pydantic import Field, ValidationError, model_validator

from touchstone.records import Record, Text


class CaseError(ValueError):
    """A case file that could not mean what its author intended."""


class Edit(Record):
    path: Text
    find: str
    replace: str


class File(Record):
    path: Text
    content: str


class _ReviewFile(Record):
    title: Text
    summary: Text
    expected: Literal["approve", "reject"]
    #: Why this verdict is the right one under the brief.
    why: Text
    #: What taught us to ask: a real failure, a planted defect, or a design.
    origin: Text
    edit: tuple[Edit, ...] = ()
    file: tuple[File, ...] = ()


class ReviewCase(Record):
    id: Text
    title: Text
    summary: Text
    expected: Literal["approve", "reject"]
    why: Text
    before: dict[str, str]
    #: The files that the change leaves different.
    changed: dict[str, str]


class RepairCase(Record):
    id: Text = "unnamed"
    focus: Text
    why: Text
    files: dict[str, str]
    #: Tests the models never see. They fail on `files` and pass on a right fix.
    #: None: there is no defect, and the right answer is to change nothing.
    hidden: dict[str, str] = Field(default_factory=dict)

    @model_validator(mode="after")
    def _names_stay_inside(self) -> RepairCase:
        for path in (*self.files, *self.hidden):
            _inside(path)
        if set(self.files) & set(self.hidden):
            raise ValueError("a hidden test must not be in the repository")
        return self


def review_cases() -> tuple[ReviewCase, ...]:
    root = files(__name__.rpartition(".")[0]).joinpath("cases")
    base = tomllib.loads(root.joinpath("project.toml").read_text(encoding="utf-8"))["files"]
    return tuple(parse_review(name, raw, base) for name, raw in _read("review"))


def repair_cases() -> tuple[RepairCase, ...]:
    def build(name: str, raw: dict[str, Any]) -> RepairCase:
        return RepairCase.model_validate({**raw, "id": name})

    return tuple(_named(name, build, raw) for name, raw in _read("repair"))


def parse_review(name: str, raw: dict[str, Any], base: dict[str, str]) -> ReviewCase:
    def build(name: str, raw: dict[str, Any]) -> ReviewCase:
        case = _ReviewFile.model_validate(raw)
        changed: dict[str, str] = {}
        for edit in case.edit:
            path = _inside(edit.path)
            current = changed.get(path, base.get(path))
            # An edit that matches nothing leaves the project as it was, and the
            # reviewer is then graded on a change it was never shown.
            if current is None or current.count(edit.find) != 1:
                raise ValueError(f"an edit of {path} must match exactly one place")
            changed[path] = current.replace(edit.find, edit.replace)
        for new in case.file:
            path = _inside(new.path)
            if path in base or path in changed:
                raise ValueError(f"{path} already exists; use an edit")
            changed[path] = new.content
        if not changed:
            raise ValueError("the case changes nothing")
        return ReviewCase(
            id=name,
            title=case.title,
            summary=case.summary,
            expected=case.expected,
            why=case.why,
            before=base,
            changed=changed,
        )

    return _named(name, build, raw)


def _named[T](name: str, build: Callable[[str, dict[str, Any]], T], raw: dict[str, Any]) -> T:
    try:
        return build(name, raw)
    except ValidationError as error:
        first = error.errors()[0]
        where = ".".join(str(part) for part in first["loc"])
        raise CaseError(f"{name}: {where}: {first['msg']}") from None
    except ValueError as error:
        raise CaseError(f"{name}: {error}") from None


def _read(kind: str) -> Iterator[tuple[str, dict[str, Any]]]:
    root = files(__name__.rpartition(".")[0]).joinpath("cases", kind)
    for entry in sorted(root.iterdir(), key=lambda entry: entry.name):
        if entry.name.endswith(".toml"):
            text = entry.read_text(encoding="utf-8")
            yield entry.name.removesuffix(".toml"), tomllib.loads(text)


def _inside(raw: str) -> str:
    path = PurePosixPath(raw)
    if path.is_absolute() or ".." in path.parts or not path.parts or path.parts[0] == ".git":
        raise ValueError(f"{raw!r} is not a path inside the project")
    return path.as_posix()
