"""Why a job failed, as far as its log and GitHub say it, and who can help.

Three things help: to run it again, to change something in the repository, which an agent can do, or
what only its owner can do, such as paying a bill or giving a token more rights. What nobody
recognises is for an agent, who reads the log first.
"""

import re
from collections.abc import Iterable, Iterator
from itertools import pairwise
from typing import Literal

from touchstone.ci_log import Line, Log, part
from touchstone.records import Record

Who = Literal["again", "agent", "owner"]
Kind = Literal[
    "billing",
    "runner",
    "approval",
    "secret",
    "foreign",
    "setting",
    "push",
    "file",
    "disk",
    "slow",
    "network",
    "upstream",
    "test",
    "check",
    "other",
]
#: The first of a kind counts, and the first rule that fits a line.
_RULES: tuple[tuple[Kind, Who, str], ...] = (
    ("billing", "owner", r"account payments have failed|spending limit|billing (?:&|and) plans"),
    (
        "runner",
        "owner",
        r"not acquired by Runner|No runner matching|lost communication with the server"
        r"|Waiting for a (?:self-hosted )?runner",
    ),
    (
        "setting",
        "owner",
        r"not permitted to create or approve pull requests|Environment \S+ not allowed"
        r"|is not allowed to deploy to|not allowed by (?:the )?(?:enterprise|organization|repo)",
    ),
    (
        "secret",
        "owner",
        r"Input required and not supplied: .*(?:token|key|secret|password)"
        r"|(?:secret|token|credential|api[ _-]?key|password)s?\b[^.]{0,60}"
        r"\b(?:is|are|was|were) (?:not set|missing|empty|expired|invalid|required)"
        r"|\b(?:missing|no|set the) [A-Z][A-Z0-9_]*(?:TOKEN|KEY|SECRET|PASSWORD)\b"
        r"|Bad credentials|Invalid API [Tt]oken|Authentication error|could not read Username"
        r"|set the \w+_TOKEN environment variable",
    ),
    (
        "push",
        "agent",
        r"Permission to \S+ denied to github-actions|refusing to allow a \S.* workflow"
        r"|\[(?:remote )?rejected\]|protected branch hook declined|failed to push some refs",
    ),
    (
        "foreign",
        "owner",
        r"Permission to \S+ denied|Resource not accessible by (?:integration|personal)"
        r"|remote: Repository not found|Could not resolve to a Repository|\b403\b.*\brepos?/",
    ),
    (
        "file",
        "agent",
        r"No such file or directory|ENOENT|FileNotFoundError|Cannot find (?:module|package|path)"
        r"|no file exists at|can't open file|file not found|\bmissing: [./~]",
    ),
    ("disk", "agent", r"No space left on device|ENOSPC"),
    ("slow", "agent", r"exceeded the maximum execution time|The operation was canceled"),
    (
        "network",
        "again",
        r"ETIMEDOUT|ECONNRESET|ECONNREFUSED|EAI_AGAIN|[Cc]onnection (?:timed out|reset)"
        r"|[Oo]peration timed out|TLS handshake timeout|context deadline exceeded|i/o timeout"
        r"|(?:request|upload|download|read|connect)\w* (?:has )?timed out"
        r"|\b50[234]\b (?:Bad Gateway|Service Unavailable|Gateway Time-?out)"
        r"|Could not resolve host|Temporary failure in name resolution|UND_ERR_\w*TIMEOUT",
    ),
    (
        "upstream",
        "agent",
        r"fetch failed|[Ff]ailed to fetch|(?:API|endpoint|request|response|query)\b[^.]{0,80}"
        r"\b(?:returned|responded|answered|failed with|was|status)\b[^.]{0,30}"
        r"\b(?:4\d\d|5\d\d|no (?:data|products|items|results)|nothing|empty|null)\b",
    ),
    (
        "test",
        "agent",
        r"^E\s{2,}|AssertionError|^\s*FAIL(?:ED)?\b|\b[1-9]\d* (?:tests? )?failed\b|[✗✘\u00d7] "
        r"|panicked at|test result: FAILED|\*\* TEST FAILED \*\*|smoke (?:test )?failed",
    ),
    (
        "check",
        "agent",
        r"error TS\d+|Would reformat|Found [1-9]\d* errors?|\berror\[E\d+\]|: error:"
        r"|\[E\d{3,}\]|\bERR_PNPM_OUTDATED_LOCKFILE|BUILD FAILED",
    ),
)
_COMPILED = tuple((kind, who, re.compile(pattern)) for kind, who, pattern in _RULES)
#: What counts more, where several things are wrong: nobody can do without the owner.
_WEIGHT: dict[Who, int] = {"owner": 0, "agent": 1, "again": 2}
_MOST, _LONG = 3, 240
#: What GitHub says of every step that failed.
_ENDED = re.compile(r"Process completed with exit code")


class Fault(Record):
    kind: Kind
    who: Who
    #: The line that says it, as a program wrote it.
    said: str = ""


def read(log: Log | None, notes: Iterable[str] = ()) -> tuple[Fault, ...]:
    """What is wrong, what only the owner can help with first. Never nothing."""
    written = tuple(_written(part(log).lines)) if log else ()
    lines = [*notes, *(line.text for line in written)]
    found: dict[Kind, Fault] = {}
    for line in lines:
        for kind, who, pattern in _COMPILED:
            if pattern.search(line):
                found.setdefault(kind, Fault(kind=kind, who=who, said=line.strip()[:_LONG]))
                break
    if not found:
        return (Fault(kind="other", who="agent", said=_last(written, lines)[:_LONG]),)
    # A time-out beside something that is really wrong is only what came of it.
    if any(each.who != "again" for each in found.values()):
        found = {kind: each for kind, each in found.items() if each.who != "again"}
    return tuple(sorted(found.values(), key=lambda each: _WEIGHT[each.who])[:_MOST])


def _written(lines: Iterable[Line]) -> Iterator[Line]:
    """What the programs wrote, without the script and its variables, which GitHub puts before."""
    lines = tuple(lines)
    heads = [at for at, line in enumerate(lines) if line.kind == "title"]
    hidden: set[int] = set()
    for at, until in pairwise([*heads, len(lines)]):
        shell = next(
            (each for each in range(at, until) if lines[each].text.startswith("shell: ")), None
        )
        if shell is None:
            continue
        end = shell + 1
        while end < until and lines[end].text.startswith(("env:", "  ")):
            end += 1
        hidden |= set(range(at, end))
    return (line for at, line in enumerate(lines) if at not in hidden)


def _last(written: Iterable[Line], lines: list[str]) -> str:
    """The last that a program called wrong, or else what came last."""
    said = [line for line in written if line.text.strip()]
    wrong = [line for line in said if line.kind in ("error", "wrong")]
    telling = [line.text for line in wrong if not _ENDED.match(line.text)]
    errors = [at for at, line in enumerate(said) if line.kind == "error"]
    before = [line.text for line in said[: errors[-1]]] if errors else lines
    return next((line.strip() for line in (*telling[-1:], *before[-1:])), "")
