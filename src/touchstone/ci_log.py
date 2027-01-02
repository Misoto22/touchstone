"""What a job of GitHub Actions wrote, line by line, and which lines of it matter.

GitHub has put stars where a secret was before it gives a log away. It is the output of programs:
whoever passes it on to an agent has to say so.
"""

import re
from typing import Literal

from touchstone.records import Record

#: Lines that are given at once, those after an error that may still belong to it, and characters
#: of one line. What is longer was written for no one.
PART, _AFTER, _WIDE = 120, 3, 400
#: Of a log, so many characters at its end.
_LARGEST = 4_000_000
_TIME = re.compile(r"^\ufeff?\d{4}-\d\d-\d\dT[\d:.]+Z ?")
_COLOUR = re.compile(r"\x1b\[[\d;?]*[A-Za-z]")
_MARK = re.compile(r"^##\[(\w+)\]")
#: How programs say that something is wrong, each in its own way.
_WRONG = re.compile(
    r"^\s*(?:E\s{2,}|error(?:\[\w+\])?:|FAIL(?:ED)?\b|[✗✘\u00d7]|panicked at"
    r"|Traceback \(most recent)|\b\w*(?:Error|Exception): "
    r"|\b\d+ (?:failed|errors?)\b|: error:|\bfatal: |\bERR!",
)

Kind = Literal["plain", "error", "warning", "title", "command", "wrong"]


class Line(Record):
    text: str
    kind: Kind = "plain"


class Log(Record):
    lines: tuple[Line, ...]


class Part(Record):
    """Some lines of a log: the first of them is the line `first`, from 0, of `total`."""

    lines: tuple[Line, ...]
    first: int
    total: int


def read(text: str) -> Log:
    return Log(lines=tuple(map(_line, text[-_LARGEST:].splitlines())))


def part(log: Log, before: int | None = None, after: int | None = None) -> Part:
    """What comes before or after a line, or else what matters: the end of the step that failed."""
    total = len(log.lines)
    if before is not None:
        last = min(max(before, 0), total)
        first = max(last - PART, 0)
    elif after is not None:
        first = min(max(after, 0), total)
        last = min(first + PART, total)
    else:
        errors = [at for at, line in enumerate(log.lines) if line.kind == "error"]
        last = min(errors[-1] + 1 + _AFTER, total) if errors else total
        first = max(last - PART, _step(log, errors[-1]) if errors else 0)
    return Part(lines=log.lines[first:last], first=first, total=total)


def matters(log: Log, most: int) -> str:
    """The same as text of at most so many characters, without the marks."""
    return "\n".join(line.text for line in part(log).lines)[-most:]


def _step(log: Log, error: int) -> int:
    """Where the step began that wrote a line."""
    return next((at for at in range(error, -1, -1) if log.lines[at].text.startswith("Run ")), 0)


def _line(raw: str) -> Line:
    text = _COLOUR.sub("", _TIME.sub("", raw))
    mark = _MARK.match(text)
    kind: Kind = "plain"
    if mark:
        kinds: dict[str, Kind] = {"error": "error", "warning": "warning", "group": "title"}
        kinds |= {"command": "command"}
        kind = kinds.get(mark[1], "plain")
        text = text[mark.end() :]
    elif text.startswith("[command]"):
        kind, text = "command", text.removeprefix("[command]")
    elif _WRONG.search(text):
        kind = "wrong"
    return Line(text=text[:_WIDE], kind=kind)
