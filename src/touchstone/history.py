"""Whether a finding says something new."""

from pathlib import PurePosixPath

from touchstone.config import Project
from touchstone.journal import OPEN, Known
from touchstone.memory import Memory
from touchstone.workspace import under

_PROSE = frozenset({".adoc", ".md", ".rst", ".txt"})


def repeated(
    title: str, paths: tuple[str, ...], known: tuple[Known, ...], memory: Memory, project: Project
) -> str:
    """Why this finding must not be raised again, or nothing.

    An open pull request holds its files: a second change to them would
    conflict. Anything settled earlier blocks the same defect in the same file,
    however it is worded now. What many changes share does not count: test files,
    and a changelog or README beside code.
    """
    for earlier in known:
        if not _meet(paths, earlier.paths, project):
            continue
        if earlier.state in OPEN:
            return f"pull request {earlier.pull} already changes this file"
        if memory.same(title, earlier.title):
            return f"it was raised before ({earlier.state}: {earlier.reason})"
    return ""


def _meet(mine: tuple[str, ...], theirs: tuple[str, ...], project: Project) -> bool:
    """Whether the files that one change is about are touched by the other."""
    return bool(
        held(mine, project) & _lasting(theirs, project)
        or _lasting(mine, project) & held(theirs, project)
    )


def held(paths: tuple[str, ...], project: Project) -> set[str]:
    """The files a change is about: its code, or its prose if it has no code."""
    lasting = _lasting(paths, project)
    return {path for path in lasting if PurePosixPath(path).suffix not in _PROSE} or lasting


def _lasting(paths: tuple[str, ...], project: Project) -> set[str]:
    return {path for path in paths if not under(path, project.test_paths)} or set(paths)
