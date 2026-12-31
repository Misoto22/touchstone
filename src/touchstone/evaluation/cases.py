"""Known changes with a known right answer, shipped as data.

A case is a small change to a small project, together with the verdict the
review brief demands for it. Cases are data rather than code so that adding the
next real failure is a file, and so that a reader can judge the expected answer
without reading the runner.
"""

from __future__ import annotations

import tomllib
from dataclasses import dataclass
from importlib.resources import files
from pathlib import PurePosixPath
from typing import Any, Literal

Verdict = Literal["approve", "reject"]

_FIELDS = {"title", "summary", "expected", "why", "origin", "edit", "file"}
_REQUIRED = ("title", "summary", "expected", "why", "origin")


class CaseError(ValueError):
    """A case file that could not mean what its author intended."""


@dataclass(frozen=True, slots=True)
class ReviewCase:
    id: str
    title: str
    summary: str
    expected: Verdict
    #: Why this verdict is the right one under the review brief.
    why: str
    #: What taught us to ask: a real failure, a planted defect, or a design.
    origin: str
    #: The project before the change, and the files the change leaves different.
    before: dict[str, str]
    changed: dict[str, str]


def load_review_cases() -> tuple[ReviewCase, ...]:
    """Every shipped review case, ordered by id."""

    root = files("touchstone.resources").joinpath("evaluation")
    base = tomllib.loads(root.joinpath("project.toml").read_text(encoding="utf-8"))["files"]
    cases = [
        parse_review_case(
            entry.name.removesuffix(".toml"),
            tomllib.loads(entry.read_text(encoding="utf-8")),
            base,
        )
        for entry in root.joinpath("review").iterdir()
        if entry.name.endswith(".toml")
    ]
    return tuple(sorted(cases, key=lambda case: case.id))


def parse_review_case(case_id: str, raw: dict[str, Any], base: dict[str, str]) -> ReviewCase:
    """Build one case, refusing anything that would test less than it claims."""

    unknown = set(raw) - _FIELDS
    if unknown:
        raise CaseError(f"{case_id}: unknown fields {sorted(unknown)}")
    for name in _REQUIRED:
        if not isinstance(raw.get(name), str) or not raw[name].strip():
            raise CaseError(f"{case_id}: {name} must be a non-empty string")
    if raw["expected"] not in {"approve", "reject"}:
        raise CaseError(f"{case_id}: expected must be approve or reject")

    changed: dict[str, str] = {}
    for edit in raw.get("edit", []):
        path = _path(case_id, edit["path"])
        current = changed.get(path, base.get(path))
        # An edit that matches nothing leaves the project as it was, and the
        # reviewer is then graded on a change it was never shown.
        if current is None or current.count(edit["find"]) != 1:
            raise CaseError(f"{case_id}: an edit of {path} must match exactly one place")
        changed[path] = current.replace(edit["find"], edit["replace"])
    for new in raw.get("file", []):
        path = _path(case_id, new["path"])
        if path in base or path in changed:
            raise CaseError(f"{case_id}: {path} already exists; use an edit")
        changed[path] = new["content"]
    if not changed:
        raise CaseError(f"{case_id}: the case changes nothing")

    return ReviewCase(
        id=case_id,
        title=raw["title"].strip(),
        summary=raw["summary"].strip(),
        expected=raw["expected"],
        why=raw["why"].strip(),
        origin=raw["origin"].strip(),
        before=dict(base),
        changed=changed,
    )


def _path(case_id: str, raw: str) -> str:
    path = PurePosixPath(raw)
    if path.is_absolute() or ".." in path.parts or not path.parts or path.parts[0] == ".git":
        raise CaseError(f"{case_id}: {raw!r} is not a path inside the project")
    return path.as_posix()
