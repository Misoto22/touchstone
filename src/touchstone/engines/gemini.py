"""Gemini, through Google's `agy` program (Antigravity) and a Google subscription.

Its own tools cannot be switched off. Those that reach this machine are denied,
and a session that turns to any other is ended before it goes on.
"""

import asyncio
import json
from typing import Any

from touchstone import toolserver
from touchstone.command import Result, environment, follow
from touchstone.config import Models
from touchstone.engines import Session, event, office
from touchstone.prices import Tokens, cost
from touchstone.sandbox import CLIENT
from touchstone.toolbox import Desk, Toolbox

#: The program refuses these itself. Without that it reads any file of this account.
_DENIED = (
    "browser(*)",
    "command(*)",
    "execute_url(*)",
    "read_file(*)",
    "read_url(*)",
    "write_file(*)",
)
#: Tools those rules refuse. The model may try them in vain.
_VAIN = ("edit_file", "read_file", "run_command", "write_file")
_OURS = "call_mcp_tool"


class Gemini:
    def __init__(self, models: Models) -> None:
        self._models = models

    def session(self, instructions: str, task: str, desk: Desk) -> Session:
        settings = self._models.of(desk.role)
        name = "-".join(filter(None, (settings.name, settings.effort if settings.name else "")))
        allowed = f"mcp({toolserver.NAME}/*)"
        rules = {"permissions": {"allow": [allowed], "deny": list(_DENIED)}}
        with office(desk) as place:
            (place.work / ".agents").mkdir()
            (place.work / ".agents" / "mcp_config.json").write_text(
                json.dumps({"mcpServers": {toolserver.NAME: place.server}}), encoding="utf-8"
            )
            reader = _Reader()
            result = follow(
                [
                    *("agy", "--no-server", "--output-format", "stream-json"),
                    *("--disable-slash-commands", "--settings", json.dumps(rules)),
                    *(("--model", name) if name else ()),
                    *("--print-timeout", f"{settings.timeout}s"),
                    *("--print", f"{instructions}\n\n{_offer(desk)}\n\n{task}"),
                ],
                reader.line,
                cwd=place.work,
                timeout=settings.timeout,
                env=environment(*CLIENT),
            )
            return Session(
                report=place.report(),
                failure=reader.failure(result),
                model=name or reader.model or "gemini",
                cost=cost(name or reader.model, reader.tokens) if reader.tokens else None,
                tokens_in=reader.tokens.all_in if reader.tokens else None,
                tokens_out=reader.tokens.out if reader.tokens else None,
                tokens=reader.tokens,
                calls=place.calls(),
            )


def _offer(desk: Desk) -> str:
    """Our tools in words: the program keeps their form in files it may not read."""
    toolbox = Toolbox(desk, lambda call: None)
    server = toolserver.build(toolbox, desk.permissions.tools(desk.role), lambda: None)
    tools = asyncio.run(server.list_tools())
    told = "\n\n".join(
        f"### {each.name}\n\n{each.description}\n\n{json.dumps(each.input_schema)}"
        for each in tools
    )
    return (
        f"## Your tools\n\nYou work only with the tools of the MCP server `{toolserver.NAME}`, "
        f"through `{_OURS}`. Every other tool is refused or ends the session. Their arguments "
        f"are given here, so do not look for files about them.\n\n{told}"
    )


class _Reader:
    def __init__(self) -> None:
        self._stop = ""
        self._is_done = False
        self.model = ""
        self.tokens: Tokens | None = None

    def line(self, text: str) -> bool:
        told = event(text)
        step = told.get("step_update") or {}
        if told.get("event") == "init":
            self.model = str((told.get("init") or {}).get("model") or "")
        elif step.get("step_type") == "tool":
            self._stop = self._looked_at(step)
        elif told.get("event") == "result":
            result = told.get("result") or {}
            self._is_done = result.get("status") == "SUCCESS"
            used = result.get("usage") or {}
            self.tokens = Tokens(
                fresh=used.get("input_tokens", 0),
                cached=used.get("cache_read_tokens", 0),
                out=used.get("output_tokens", 0) + used.get("thinking_tokens", 0),
            )
        return not self._stop

    @staticmethod
    def _looked_at(step: dict[str, Any]) -> str:
        name = step.get("tool_name")
        given = (step.get("tool_info") or {}).get("parameters") or {}
        is_ours = name == _OURS and given.get("ServerName") == toolserver.NAME
        is_vain = name in _VAIN and step.get("state") != "DONE"
        return "" if is_ours or is_vain else "the gemini session used a tool it was not given"

    def failure(self, result: Result) -> str:
        if result.code == 127:
            return "the agy CLI is not installed"
        if self._stop:
            return self._stop
        if result.timed_out:
            return "the gemini session ran out of time"
        return "" if self._is_done and result.ok else "the gemini session failed"
