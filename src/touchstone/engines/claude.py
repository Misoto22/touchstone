"""Claude, through the official `claude` program.

Its built-in tools are switched off, so a session can do nothing that `toolbox`
does not offer.
"""

import json
from pathlib import Path
from typing import Any

from touchstone import toolserver
from touchstone.command import Result, environment, follow, run
from touchstone.config import Models
from touchstone.engines import Session, event, office, patience
from touchstone.prices import Tokens
from touchstone.sandbox import CLIENT
from touchstone.toolbox import Desk

#: Variables that make the CLI bill an API account, or call another service.
API_LOGIN = ("ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "ANTHROPIC_BASE_URL")
#: A year-long subscription login for machines without a browser.
SUBSCRIPTION_LOGIN = "CLAUDE_CODE_OAUTH_TOKEN"
#: What the CLI calls its login when no API key is in use.
_SUBSCRIPTION = ("none", "oauth", SUBSCRIPTION_LOGIN)
_TOKENS_IN = ("input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens")


class Claude:
    def __init__(self, models: Models, home: str = "") -> None:
        self._models = models
        #: The folder of the account that pays. Empty: the one this machine uses.
        self._home = home

    def session(self, instructions: str, task: str, desk: Desk) -> Session:
        settings = self._models.of(desk.role)
        with office(desk) as place:
            reader = _Reader(self._models, desk.permissions.tools(desk.role))
            servers = json.dumps({"mcpServers": {toolserver.NAME: place.server}})
            result = follow(
                [
                    *("claude", "--print", "--verbose", "--output-format", "stream-json"),
                    *(("--model", settings.name) if settings.name else ()),
                    *(("--effort", settings.effort) if settings.effort else ()),
                    *("--max-budget-usd", f"{settings.budget:g}"),
                    *("--system-prompt", instructions),
                    *("--tools", "", "--setting-sources", "", "--no-session-persistence"),
                    *("--strict-mcp-config", "--mcp-config", servers),
                    *("--allowedTools", ",".join(reader.expected)),
                ],
                reader.line,
                cwd=place.work,
                timeout=settings.timeout,
                env=self._environment(desk),
                stdin=task,
            )
            return Session(
                report=place.report(),
                failure=reader.failure(result),
                model=reader.model or settings.name,
                cost=reader.result.get("total_cost_usd"),
                tokens_in=reader.tokens(*_TOKENS_IN),
                tokens_out=reader.tokens("output_tokens"),
                tokens=reader.spent(),
                calls=place.calls(),
                exhausted=reader.exhausted,
                allowance=reader.allowance,
            )

    def check(self) -> str:
        """Why the CLI cannot be used, or nothing. Costs no model call."""
        result = run(["claude", "auth", "status"], cwd=Path.cwd(), env=self._login(), timeout=60)
        if result.code == 127:
            return "the claude CLI is not installed"
        return "" if result.ok else "the claude CLI is not signed in; run `claude auth login`"

    def _environment(self, desk: Desk) -> dict[str, str]:
        return (
            environment(*CLIENT)
            | self._login()
            | {
                "MCP_TOOL_TIMEOUT": str(patience(desk) * 1000),
                "CLAUDE_CODE_DISABLE_AUTO_MEMORY": "1",
                "ENABLE_CLAUDEAI_MCP_SERVERS": "false",
            }
        )

    def _login(self) -> dict[str, str]:
        if self._models.login == "api-key":
            return environment(*API_LOGIN, "CLAUDE_CONFIG_DIR")
        return login(self._home)


def login(home: str = "") -> dict[str, str]:
    """What the program needs to find the subscription of one account."""
    if home:
        # A login in the environment would pay instead of the account of that folder.
        return {"CLAUDE_CONFIG_DIR": home}
    return environment(SUBSCRIPTION_LOGIN, "CLAUDE_CONFIG_DIR")


class _Reader:
    """Follows a session, and ends it as soon as something is not as agreed."""

    def __init__(self, models: Models, tools: tuple[str, ...]) -> None:
        self._models = models
        self._stop = ""
        self.expected = tuple(f"mcp__{toolserver.NAME}__{name}" for name in tools)
        self.model = ""
        self.result: dict[str, Any] = {}
        self.exhausted = False
        self.allowance: dict[str, float] = {}

    def line(self, text: str) -> bool:
        told = event(text)
        kind = told.get("type")
        if kind == "system" and told.get("subtype") == "init":
            self._stop = self._started(told)
        elif kind == "rate_limit_event":
            self._stop = self._limited(told.get("rate_limit_info") or {})
            self.exhausted = bool(self._stop)
        elif kind == "result":
            self.result = told
        return not self._stop

    def failure(self, result: Result) -> str:
        if result.code == 127:
            return "the claude CLI is not installed"
        if self._stop:
            return self._stop
        if result.timed_out:
            return "the claude session ran out of time"
        if self.result.get("api_error") == "no_credential":
            return "the claude CLI is not signed in"
        if not self.result or self.result.get("is_error") or not result.ok:
            # Only the kind of error. The result text can quote a repository.
            name = self.result.get("subtype")
            known = isinstance(name, str) and name.startswith("error_")
            return f"the claude session failed ({name})" if known else "the claude session failed"
        return ""

    def tokens(self, *names: str) -> int | None:
        usage = self.result.get("usage")
        counts = [usage.get(name) for name in names] if isinstance(usage, dict) else []
        return sum(count for count in counts if count) if any(counts) else None

    def spent(self) -> Tokens | None:
        usage = self.result.get("usage")
        if not isinstance(usage, dict):
            return None
        kept = (usage.get("cache_creation") or {}).get("ephemeral_1h_input_tokens") or 0
        return Tokens(
            fresh=usage.get("input_tokens") or 0,
            cached=usage.get("cache_read_input_tokens") or 0,
            written=max(0, (usage.get("cache_creation_input_tokens") or 0) - kept),
            kept=kept,
            out=usage.get("output_tokens") or 0,
        )

    def _started(self, told: dict[str, Any]) -> str:
        """Checked before the first answer, so a wrong setup is not paid for."""
        self.model = str(told.get("model") or "")
        source = told.get("apiKeySource")
        if self._models.login == "subscription" and source not in _SUBSCRIPTION:
            return "the claude CLI would not use the subscription"
        if set(told.get("tools") or ()) != set(self.expected):
            return "the claude CLI offers other tools than it was given"
        return ""

    def _limited(self, info: dict[str, Any]) -> str:
        if self._models.login != "subscription":
            return ""
        windows = info.get("unifiedWindows") or {}
        # The names of windows are the service's words, and few.
        now = {str(name)[:20]: each.get("utilization") or 0 for name, each in windows.items()}
        self.allowance.update(now)
        if info.get("status") == "rejected":
            return "the subscription's usage limit is reached"
        for name, used in now.items():
            if used >= self._models.max_usage:
                return f"{used:.0%} of the {name} subscription window is used"
        return ""
