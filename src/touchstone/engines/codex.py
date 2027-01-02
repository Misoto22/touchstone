"""GPT models, through the official `codex` program and a ChatGPT subscription.

Its own tools are switched off, and it runs in an empty folder that it may only
read. A session that still does something by itself is ended.
"""

import json
from typing import Any

from touchstone import toolserver
from touchstone.command import Result, environment, follow
from touchstone.config import Models
from touchstone.engines import Session, event, office, patience
from touchstone.prices import Tokens, cost
from touchstone.sandbox import CLIENT
from touchstone.toolbox import Desk

#: What the program can do besides our tools.
_OFF = (
    "apps",
    "browser_use",
    "browser_use_external",
    "computer_use",
    "goals",
    "hooks",
    "image_generation",
    "in_app_browser",
    "multi_agent",
    "plugins",
    "shell_tool",
    "sleep_tool",
    "tool_suggest",
    "unified_exec",
    "view_image",
)
#: What an item of a sound session can be, besides a call of our tools.
_HARMLESS = ("agent_message", "error", "reasoning", "todo_list")
#: The model calls our tools from a script, which these two run. It reaches nothing else.
_SCRIPT = ("exec", "wait")


class Codex:
    def __init__(self, models: Models) -> None:
        self._models = models

    def session(self, instructions: str, task: str, desk: Desk) -> Session:
        settings = self._models.of(desk.role)
        with office(desk) as place:
            reader = _Reader()
            server = f"mcp_servers.{toolserver.NAME}"
            given = {
                "approval_policy": "never",
                "web_search": "disabled",
                "developer_instructions": instructions,
                f"{server}.command": place.server["command"],
                f"{server}.args": place.server["args"],
                f"{server}.tool_timeout_sec": patience(desk),
                f"{server}.default_tools_approval_mode": "approve",
                # The program passes on next to nothing by itself.
                f"{server}.env": environment(*CLIENT),
            }
            if settings.effort:
                given["model_reasoning_effort"] = settings.effort
            result = follow(
                [
                    *("codex", "exec", "--json", "--ephemeral", "--skip-git-repo-check"),
                    *("--ignore-user-config", "--ignore-rules", "--sandbox", "read-only"),
                    *(part for name in _OFF for part in ("--disable", name)),
                    *(("--model", settings.name) if settings.name else ()),
                    *(part for name in given for part in ("-c", f"{name}={_toml(given[name])}")),
                    "-",
                ],
                reader.line,
                cwd=place.work,
                timeout=settings.timeout,
                env=environment("CODEX_HOME"),
                stdin=task,
            )
            return Session(
                report=place.report(),
                failure=reader.failure(result),
                model=settings.name or "codex",
                cost=cost(settings.name, reader.tokens) if reader.tokens else None,
                tokens_in=reader.tokens.all_in if reader.tokens else None,
                tokens_out=reader.tokens.out if reader.tokens else None,
                tokens=reader.tokens,
                calls=place.calls(),
            )


def _toml(value: Any) -> str:
    if isinstance(value, dict):
        return (
            "{" + ", ".join(f"{_toml(name)} = {_toml(each)}" for name, each in value.items()) + "}"
        )
    # A JSON string is one of TOML too, as long as it is not split into surrogates.
    return json.dumps(value, ensure_ascii=False).replace("\x7f", "\\u007f")


class _Reader:
    def __init__(self) -> None:
        self._stop = ""
        self._is_done = False
        self.tokens: Tokens | None = None

    def line(self, text: str) -> bool:
        told = event(text)
        kind = told.get("type")
        if kind in ("item.started", "item.completed"):
            self._stop = self._looked_at(told.get("item") or {})
        elif kind == "turn.completed":
            self._is_done = True
            used = told.get("usage") or {}
            cached, written = (
                used.get("cached_input_tokens", 0),
                used.get("cache_write_input_tokens", 0),
            )
            self.tokens = Tokens(
                fresh=max(0, used.get("input_tokens", 0) - cached - written),
                cached=cached,
                written=written,
                out=used.get("output_tokens", 0),
            )
        return not self._stop

    @staticmethod
    def _looked_at(item: dict[str, Any]) -> str:
        kind = item.get("type")
        if kind == "mcp_tool_call" and item.get("server") == toolserver.NAME:
            return ""
        if kind in _HARMLESS or (kind == "tool_call" and item.get("tool") in _SCRIPT):
            return ""
        return "the codex session used a tool it was not given"

    def failure(self, result: Result) -> str:
        if result.code == 127:
            return "the codex CLI is not installed"
        if self._stop:
            return self._stop
        if result.timed_out:
            return "the codex session ran out of time"
        return "" if self._is_done and result.ok else "the codex session failed"
