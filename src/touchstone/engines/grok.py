"""Grok, through the official `grok` program and the subscription it is signed in to.

Of its own tools only the two that find and call those of a server are left. Every other
is taken away, refused by its rules besides, and ends the session if one is used all the same.
"""

import json
import os
import uuid
from pathlib import Path
from typing import Any

from touchstone import toolserver
from touchstone.command import Result, environment, follow, run
from touchstone.config import Models
from touchstone.engines import Office, Session, event, office, patience
from touchstone.prices import Tokens, cost
from touchstone.sandbox import CLIENT
from touchstone.toolbox import Desk

#: The program knows its tools under two names: these are for its options,
_KEPT = "CallMcpTool,GetMcpTools"
_TAKEN = "FetchMcpResource,ListMcpResources"
#: and these are what it says it offers.
_CALL, _FIND = "use_tool", "search_tool"
#: What it refuses by itself, also when a tool is there. Without `Read` it would take the
#: arguments of a call from any file of this account.
_DENIED = ("Bash", "Edit", "Write", "Read", "Grep", "WebFetch", "WebSearch")
_OFF = {
    "GROK_DISABLE_AUTOUPDATER": "1",
    "GROK_FEEDBACK_ENABLED": "0",
    "GROK_GOAL": "0",
    "GROK_MEMORY": "0",
    "GROK_SUBAGENTS": "0",
    "GROK_TELEMETRY_TRACE_UPLOAD": "0",
    "GROK_WORKFLOWS": "0",
    # Our server is named in the empty folder it works in, which nobody else writes to.
    "GROK_FOLDER_TRUST": "0",
    # A background service that somebody else started would have their environment.
    "GROK_CONFIG": '{"features": {"shared_daemon": false}}',
}
#: How it says that a subscription pays. `user` is an API key.
_SUBSCRIPTION = "oauth"
#: Fresh input, input from the cache, written to it, and output, in all and for each model.
_IN_ALL = (
    "input_tokens",
    "cache_read_input_tokens",
    "cache_creation_input_tokens",
    "output_tokens",
)
_BY_MODEL = ("inputTokens", "cacheReadInputTokens", "cacheCreationInputTokens", "outputTokens")


class Grok:
    def __init__(self, models: Models) -> None:
        self._models = models

    def session(self, instructions: str, task: str, desk: Desk) -> Session:
        settings = self._models.of(desk.role)
        with office(desk) as place:
            reader = _Reader(desk.permissions.tools(desk.role))
            env, id_ = _environment(place.work), str(uuid.uuid4())
            _name_server(place, desk)
            result = follow(
                [
                    *("grok", "-p", "--verbatim", "--session-id", id_),
                    *("--output-format", "streaming-messages-json", "--no-auto-update"),
                    *(("--model", settings.name) if settings.name else ()),
                    *(("--effort", settings.effort) if settings.effort else ()),
                    # Each call of a tool, and as many looks at what there is.
                    *("--max-turns", str(2 * desk.calls)),
                    *("--system-prompt-override", instructions),
                    *("--tools", _KEPT, "--disallowed-tools", _TAKEN),
                    *("--no-subagents", "--no-memory", "--no-plan", "--disable-web-search"),
                    *("--permission-mode", "dontAsk", "--allow", f"MCPTool({toolserver.NAME}__*)"),
                    *(part for name in _DENIED for part in ("--deny", name)),
                ],
                reader.line,
                cwd=place.work,
                timeout=settings.timeout,
                env=env,
                stdin=task,
            )
            if reader.has_begun:
                # It keeps every session, and has no way to be told not to.
                run(["grok", "sessions", "delete", id_], cwd=place.work, env=env, timeout=30)
            return Session(
                report=place.report(),
                failure=reader.failure(result),
                model=reader.model or settings.name or "grok",
                cost=reader.cost(),
                tokens_in=reader.tokens.all_in if reader.tokens else None,
                tokens_out=reader.tokens.out if reader.tokens else None,
                tokens=reader.tokens,
                calls=place.calls(),
            )


def _environment(work: Path) -> dict[str, str]:
    """It finds its login, and nothing that Claude Code, Cursor or Codex keep for their own use."""
    home = work / ".home"
    home.mkdir()
    kept = os.environ.get("GROK_HOME") or str(Path.home() / ".grok")
    return environment() | _OFF | {"HOME": str(home), "GROK_HOME": kept}


def _name_server(place: Office, desk: Desk) -> None:
    def table(name: str, given: dict[str, Any]) -> list[str]:
        # A JSON string or list is one of TOML too.
        lines = [f"{key} = {json.dumps(each, ensure_ascii=False)}" for key, each in given.items()]
        return [f"[mcp_servers.{name}]", *lines]

    told = place.server | {"tool_timeout_sec": patience(desk)}
    # Its own home is not the one that the tools have to work with.
    lines = table(toolserver.NAME, told) + table(f"{toolserver.NAME}.env", environment(*CLIENT))
    (place.work / ".grok").mkdir()
    (place.work / ".grok" / "config.toml").write_text("\n".join(lines) + "\n", encoding="utf-8")


def _tokens(given: dict[str, Any], names: tuple[str, str, str, str]) -> Tokens:
    fresh, cached, written, out = (given.get(name) or 0 for name in names)
    return Tokens(fresh=fresh, cached=cached, written=written, out=out)


class _Reader:
    """Follows a session, and ends it as soon as something is not as agreed."""

    def __init__(self, tools: tuple[str, ...]) -> None:
        self._ours = {f"{toolserver.NAME}__{name}" for name in tools}
        self._stop = ""
        self._result: dict[str, Any] = {}
        self.has_begun = False
        self.model = ""

    def line(self, text: str) -> bool:
        told = event(text)
        kind = told.get("type")
        # Without a session there is only the reason, which comes next.
        if kind == "system" and told.get("subtype") == "init" and told.get("session_id"):
            self._stop = self._started(told)
        elif kind == "assistant":
            for block in (told.get("message") or {}).get("content") or ():
                self._stop = self._stop or self._looked_at(block)
        elif kind == "result":
            self._result = told
        return not self._stop

    def _started(self, told: dict[str, Any]) -> str:
        self.has_begun = True
        self.model = str(told.get("model") or "")
        if told.get("apiKeySource") != _SUBSCRIPTION:
            return "the grok CLI would not use the subscription"
        if set(told.get("tools") or ()) != {_CALL, _FIND}:
            return "the grok CLI offers other tools than it was given"
        return ""

    def _looked_at(self, block: dict[str, Any]) -> str:
        if not str(block.get("type")).endswith("tool_use") or block.get("name") == _FIND:
            return ""
        given = block.get("input") or {}
        is_ours = block.get("name") == _CALL and given.get("tool_name") in self._ours
        if is_ours and "tool_input_file" not in given:
            return ""
        return "the grok session used a tool it was not given"

    def failure(self, result: Result) -> str:
        if result.code == 127:
            return "the grok CLI is not installed"
        if self._stop:
            return self._stop
        if result.timed_out:
            return "the grok session ran out of time"
        if not self.has_begun and "Not signed in" in str(self._result.get("errors")):
            return "the grok CLI is not signed in"
        if self._result.get("subtype") == "error_max_turns":
            return "the grok session ran out of turns"
        # An answer that was cut off or refused is no error to the program.
        is_done = self._result.get("stop_reason") == "end_turn" and not self._result["is_error"]
        return "" if is_done and result.ok else "the grok session failed"

    @property
    def tokens(self) -> Tokens | None:
        # All zero is how it says that it does not know.
        used = _tokens(self._result.get("usage") or {}, _IN_ALL)
        return used if used != Tokens() else None

    def cost(self) -> float | None:
        """At the API. It says itself 0 for a subscription, and may turn to several models."""
        rows = (self._result.get("modelUsage") or {}).items()
        prices = [cost(name, _tokens(each, _BY_MODEL)) for name, each in rows]
        known = [each for each in prices if each is not None]
        return sum(known) if known and len(known) == len(prices) else None
