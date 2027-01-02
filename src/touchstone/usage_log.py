"""The numbers in the records of Claude Code and Codex, and nothing that was said there.

Another machine runs this very file with its own Python, which is why it needs nothing
but the standard library of Python 3.9.
"""

from __future__ import annotations

import datetime as dt
import functools
import json
import os
import time
from pathlib import Path

#: Bytes after which what was read is handed over.
PIECE = 64_000_000
#: What Claude Code calls a message that no model wrote.
_MADE_UP = "<synthetic>"
#: What an odd line leads to. It says nothing against the others.
_ODD = (AttributeError, KeyError, TypeError, ValueError)
#: Where the count of output tokens is in a row.
_OUT = 10


class _Claude:
    """Reads the lines of one Claude Code session, each of which says everything itself."""

    def __init__(self, path, context):
        self.context = context

    def read(self, line):
        if b'"usage"' not in line or b'"assistant"' not in line:
            return None
        told = json.loads(line)
        if told.get("type") != "assistant":
            return None
        message = told["message"]
        if message["model"] == _MADE_UP:
            return None
        used = message["usage"]
        kept = (used.get("cache_creation") or {}).get("ephemeral_1h_input_tokens") or 0
        return [
            message["id"],
            _time(told["timestamp"]),
            "claude",
            message["model"],
            told.get("effort") or "",
            _project(told.get("cwd") or ""),
            used.get("input_tokens") or 0,
            used.get("cache_read_input_tokens") or 0,
            max(0, (used.get("cache_creation_input_tokens") or 0) - kept),
            kept,
            used.get("output_tokens") or 0,
        ]


class _Codex:
    """Reads the lines of one Codex session, whose model is told apart from its tokens."""

    def __init__(self, path, context):
        # An archived session keeps its name, so that it is not counted again.
        self._name = path.name
        self.context = context

    def read(self, line):
        if b'"token_count"' not in line and b'"turn_context"' not in line:
            return None
        told = json.loads(line)
        given = told.get("payload") or {}
        if told.get("type") == "turn_context":
            project = _project(given.get("cwd") or "")
            self.context = [given.get("model") or "", given.get("effort") or "", project]
            return None
        # Without `info` it is only about the limits.
        if given.get("type") != "token_count" or not given.get("info"):
            return None
        used = given["info"].get("last_token_usage") or {}
        cached = used.get("cached_input_tokens") or 0
        written = used.get("cache_write_input_tokens") or 0
        # It says the same numbers more than once, and then the sum has not moved.
        total = given["info"]["total_token_usage"]["total_tokens"]
        model, effort, project = self.context
        return [
            f"codex {self._name} {total}",
            _time(told["timestamp"]),
            "codex",
            model or "unknown",
            effort,
            project,
            max(0, (used.get("input_tokens") or 0) - cached - written),
            cached,
            written,
            0,
            used.get("output_tokens") or 0,
        ]


_KINDS = {"claude": _Claude, "codex": _Codex}


def found(claude, codex, days):
    """The records that changed in so many days, the latest first, each with its kind.

    `claude` are the folders of all accounts, and `codex` is the one of Codex.
    """
    places = [(Path(home) / "projects", "claude") for home in claude]
    places += [(Path(codex) / name, "codex") for name in ("sessions", "archived_sessions")]
    oldest, all_ = time.time() - days * 86400, []
    for place, kind in places:
        for path in place.rglob("*.jsonl"):
            try:
                changed = path.stat().st_mtime
            except OSError:
                continue  # It went away meanwhile.
            if changed >= oldest:
                all_.append((changed, path, kind))
    all_.sort(key=lambda each: each[0], reverse=True)
    return [(path, kind) for _, path, kind in all_]


def piece(path, kind, done, context):
    """The next rows of a record, how far it is read then, its context, and if there is more.

    Nothing where nothing is new. `done` and `context` are what the last piece ended with.
    """
    try:
        with path.open("rb") as handle:
            size = handle.seek(0, 2)
            if size == done:
                return None
            if size < done:
                # Somebody has written it anew.
                done, context = 0, ["", "", ""]
            handle.seek(done)
            reader, rows, start, has_more = _KINDS[kind](path, list(context)), {}, done, False
            for line in handle:
                if not line.endswith(b"\n"):
                    break  # It is being written.
                done += len(line)
                try:
                    row = reader.read(line)
                except _ODD:
                    continue
                # A later line of a message knows more than an earlier one.
                if row and (row[0] not in rows or row[_OUT] >= rows[row[0]][_OUT]):
                    rows[row[0]] = row
                if done - start >= PIECE:
                    has_more = True
                    break
    except OSError:
        return None
    return list(rows.values()), done, reader.context, has_more


def _time(text):
    # Before Python 3.11 the letter for UTC was not understood.
    return dt.datetime.fromisoformat(text.replace("Z", "+00:00")).timestamp()


@functools.cache
def _project(folder):
    """The name of the repository that a session ran in, without asking Git."""
    place = Path(folder.partition("/.claude/worktrees/")[0])
    for each in (place, *place.parents):
        mark = each / ".git"
        try:
            if mark.is_dir():
                return each.name
            if mark.is_file():
                # A worktree says where its repository is.
                home, is_worktree, _ = mark.read_text().strip().partition("/.git/worktrees/")
                return Path(home).name if is_worktree else each.name
        except OSError:
            break
    return place.name


def tell(asked):
    """Print what is new since `asked`, one piece a line, and `end` once that was all."""
    os.nice(10)
    home = Path.home()
    for path, kind in found([home / ".claude"], home / ".codex", asked["days"]):
        done, context = asked["known"].get(str(path), (0, ["", "", ""]))
        while True:
            new = piece(path, kind, done, context)
            if not new:
                break
            rows, done, context, has_more = new
            told = {"path": str(path), "rows": rows, "done": done, "context": context}
            print(json.dumps(told), flush=True)
            if not has_more:
                break
    print("end", flush=True)
