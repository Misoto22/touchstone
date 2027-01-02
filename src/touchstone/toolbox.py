"""The tools a model works with. It has no others.

Every read, edit and test of a session goes through here, so this is where the
session is limited: to one tree, to the tools of its role, to a number of
calls, and to answers a program can use. A refused call says why, and the
model can correct itself within the same session.
"""

import os
import time
from collections.abc import Callable, Iterator
from fnmatch import fnmatchcase
from pathlib import Path, PurePosixPath
from typing import Any

import regex
from pydantic import Field

from touchstone.config import Memory as MemorySettings
from touchstone.config import Project
from touchstone.config import Sandbox as SandboxSettings
from touchstone.journal import Journal
from touchstone.memory import Memory
from touchstone.permissions import Permissions, Role
from touchstone.records import Call, Finding, Record, Review, Suspect, Text
from touchstone.sandbox import Sandbox
from touchstone.workspace import under

#: Directories that hold what tools produce, not what people write.
_SKIPPED = {".git", ".venv", "venv", "node_modules", "__pycache__", "dist", "build", ".next"}
_LINES = 400
_MATCHES = 80
_FILES = 300
_OUTPUT = 6_000
_LARGEST = 1_000_000
#: Seconds one search may take. A pattern can be written so that it never ends.
_SEARCH = 20


class ToolError(ValueError):
    """A call that was refused. The model reads the message."""


class Desk(Record):
    """Everything one session's tools need, as data another process can read."""

    #: The run this session belongs to.
    run: str
    role: Role
    tree: Path
    project: Project
    sandbox: SandboxSettings
    memory: MemorySettings
    permissions: Permissions
    journal: Path
    calls: int = Field(gt=0)


class Report(Record):
    """What a session handed in, and with which tool."""

    tool: Text
    value: dict[str, Any]


class Toolbox:
    def __init__(self, desk: Desk, log: Callable[[Call], None] = lambda call: None) -> None:
        self._desk = desk
        self._root = desk.tree.resolve()
        self._files_allowed = desk.permissions.files
        self._sandbox = Sandbox(desk.sandbox)
        self._log = log
        self._journal = Journal(desk.journal)
        self._used = 0
        self._lines: tuple[int, int, int] | None = None
        self.report: Report | None = None

    def call(self, name: str, **arguments: Any) -> str:
        """Use one tool. Raises `ToolError` when the call is refused."""
        if name not in self._desk.permissions.tools(self._desk.role):
            raise ToolError(f"there is no tool {name}")
        reporting = name.startswith("report_")
        if self._used >= self._desk.calls and not reporting:
            raise ToolError("the tool budget is spent; report what you have now")
        self._used += 1
        self._lines = None
        target = str(arguments.get("path", ""))[:200]
        # Before the work: a test run takes minutes, and somebody may be watching.
        self._journal.using(self._desk.run, name, target)
        started, clock, refusal = time.time(), time.monotonic(), "it failed"
        try:
            answer = getattr(self, name)(**arguments)
            refusal = ""
            return answer
        except ToolError as error:
            refusal = str(error)[:200]
            raise
        finally:
            self._log(
                Call(
                    tool=name,
                    target=target,
                    started=started,
                    seconds=round(time.monotonic() - clock, 3),
                    refusal=refusal,
                    lines=self._lines,
                )
            )

    # Reading

    def list_files(self, pattern: str = "*") -> str:
        """List files whose path matches a glob pattern. `*` also crosses directories."""
        found = [path for path in self._files() if fnmatchcase(path, pattern)]
        return _listing(found, _FILES) or "no file matches"

    def search(self, pattern: str, path: str = "") -> str:
        """Search file contents with a regular expression, optionally below one path."""
        try:
            expression = regex.compile(pattern)
        except regex.error as error:
            raise ToolError(f"not a regular expression: {error}") from None
        found = []
        end = time.monotonic() + _SEARCH
        for name in self._files():
            if path and not under(name, (path,)):
                continue
            text = self._text(name)
            for number, line in enumerate(text.splitlines(), 1) if text else ():
                try:
                    hit = expression.search(line, timeout=max(end - time.monotonic(), 0.001))
                except TimeoutError:
                    raise ToolError("the search took too long; use a simpler pattern") from None
                if hit:
                    found.append(f"{name}:{number}: {line.strip()[:200]}")
                    if len(found) > _MATCHES:
                        return _listing(found, _MATCHES)
        return "\n".join(found) or "no match"

    def read_file(self, path: str, first_line: int = 1, last_line: int = 0) -> str:
        """Read a file with line numbers. Long files come in parts of 400 lines."""
        target = self._inside(path)
        if not target.is_file():
            raise ToolError(f"{path} is not a file")
        text = self._text(path)
        if text is None:
            raise ToolError(f"{path} is not a text file, or is too large")
        lines = text.splitlines()
        first = max(first_line, 1)
        last = min(last_line or len(lines), first + _LINES - 1, len(lines))
        body = "\n".join(f"{n}\t{lines[n - 1]}" for n in range(first, last + 1))
        self._lines = (first, last, len(lines))
        more = f"\n({len(lines)} lines in all)" if last < len(lines) else ""
        return (body + more) or "the file is empty"

    def recall(self, query: str) -> str:
        """Search earlier findings, why people declined them, and the project's own documents."""
        found = Memory(self._desk.journal, self._desk.memory).search(query)
        return (
            "\n\n".join(f"[{item.kind}] {item.title}\n{item.body}" for item in found) or "nothing"
        )

    # Changing

    def edit_file(self, path: str, old_text: str, new_text: str) -> str:
        """Replace one exact piece of text. It has to occur exactly once in the file."""
        target = self._writable(path)
        text = self._text(path) if target.is_file() else None
        if text is None:
            raise ToolError(f"{path} is not a text file")
        count = text.count(old_text) if old_text else 0
        if count != 1:
            raise ToolError(f"old_text occurs {count} times in {path}; it has to occur once")
        _write(target, text.replace(old_text, new_text))
        return f"changed {path}"

    def write_file(self, path: str, content: str) -> str:
        """Create a file. An existing file is changed with edit_file instead."""
        target = self._writable(path)
        if target.exists():
            raise ToolError(f"{path} exists; change it with edit_file")
        target.parent.mkdir(parents=True, exist_ok=True)
        _write(target, content)
        return f"wrote {path}"

    def run_tests(self, paths: list[str] | None = None) -> str:
        """Run the named test files, or the whole suite when none is named."""
        project = self._desk.project
        for path in paths or ():
            self._test_file(path)
        result = self._sandbox.run(
            (*project.test, *(paths or ())), tree=self._root, timeout=project.timeout
        )
        ending = "ran out of time" if result.timed_out else f"exit code {result.code}"
        return f"{ending}\n{(result.stdout + result.stderr).strip()[-_OUTPUT:]}"

    # Reporting

    def report_suspects(self, suspects: list[Suspect]) -> str:
        """Hand in the places worth a closer look, the most promising first. May be empty."""
        for suspect in suspects:
            for path in suspect.paths:
                if not self._inside(path).is_file():
                    raise ToolError(f"{path} is not a file")
        return self._hand_in("report_suspects", {"suspects": [s.model_dump() for s in suspects]})

    def report_fix(self, finding: Finding) -> str:
        """Hand in the defect you fixed. The files are taken as they are now."""
        for path in finding.tests:
            self._test_file(path)
        return self._hand_in("report_fix", finding.model_dump())

    def report_nothing(self, summary: str) -> str:
        """Hand in that there is nothing to fix, and what you examined."""
        if not summary.strip():
            raise ToolError("say what you examined")
        return self._hand_in("report_nothing", {"summary": summary.strip()})

    def report_verdict(self, review: Review) -> str:
        """Hand in your verdict on the change."""
        return self._hand_in("report_verdict", review.model_dump())

    def _hand_in(self, tool: str, value: dict[str, Any]) -> str:
        self.report = Report(tool=tool, value=value)
        return "received; you are done"

    # Limits

    def _inside(self, path: str) -> Path:
        """The real file behind `path`, which a link must not move out of the tree."""
        name = PurePosixPath(path)
        target = (self._root / name).resolve()
        if name.is_absolute() or not target.is_relative_to(self._root):
            raise ToolError(f"{path} is outside the repository")
        relative = target.relative_to(self._root).as_posix()
        # Both names: the one asked for, and the one a link leads to.
        for each in (relative, name.as_posix()):
            why = self._files_allowed.why_not_read(each)
            if why:
                raise ToolError(why)
        return target

    def _writable(self, path: str) -> Path:
        target = self._inside(path)
        if target == self._root or target.is_dir():
            raise ToolError(f"{path} is a directory")
        why = self._files_allowed.why_not_change(target.relative_to(self._root).as_posix())
        if why:
            raise ToolError(why)
        return target

    def _test_file(self, path: str) -> None:
        if not under(path, self._desk.project.test_paths) or not self._inside(path).is_file():
            places = ", ".join(self._desk.project.test_paths)
            raise ToolError(f"{path} is not a test file under {places}")

    def _files(self) -> Iterator[str]:
        for directory, names, files in os.walk(self._root):
            names[:] = sorted(name for name in names if name not in _SKIPPED)
            for name in sorted(files):
                path = (Path(directory) / name).relative_to(self._root).as_posix()
                if not self._files_allowed.why_not_read(path):
                    yield path

    def _text(self, path: str) -> str | None:
        """A file's text, or nothing for what cannot be read as text."""
        try:
            target = self._inside(path)
            if not target.is_file() or target.stat().st_size > _LARGEST:
                return None
            # Line endings stay as they are, or an edit would change every line.
            with target.open(encoding="utf-8", newline="") as handle:
                return handle.read()
        except ToolError, OSError, UnicodeDecodeError:
            return None


def _write(target: Path, text: str) -> None:
    with target.open("w", encoding="utf-8", newline="") as handle:
        handle.write(text)


def _listing(found: list[str], limit: int) -> str:
    more = [f"(more than {limit}; narrow it down)"] if len(found) > limit else []
    return "\n".join([*found[:limit], *more])
