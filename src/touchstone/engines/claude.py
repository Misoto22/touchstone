"""Claude Code, through `claude -p`."""

from __future__ import annotations

import json
from pathlib import Path
from typing import Any

from touchstone.command import Result, environment, run
from touchstone.config import Engine as Settings
from touchstone.engines.base import Session

#: Publishing belongs to the pipeline, and secrets to nobody.
DENIED = ("Bash(git push:*)", "Bash(git commit:*)", "Bash(gh:*)", "Read(./.env)", "Read(./.env.*)")


class Claude:
    def __init__(self, settings: Settings) -> None:
        self._settings = settings

    def author(self, prompt: str, *, tree: Path, commands: tuple[tuple[str, ...], ...]) -> Session:
        allowed = ["Read", "Grep", "Glob", "Edit", "Write", "Bash(git log:*)", "Bash(git diff:*)"]
        allowed += [f"Bash({' '.join(command)}:*)" for command in commands]
        return self._session(prompt, tree, "--allowedTools", *allowed)

    def review(self, prompt: str, *, tree: Path, schema: dict[str, Any]) -> Session:
        tools = ("--tools", "Read,Grep,Glob", "--allowedTools", "Read", "Grep", "Glob")
        return self._session(prompt, tree, "--json-schema", json.dumps(schema), *tools)

    def _session(self, prompt: str, tree: Path, *arguments: str) -> Session:
        model = ("--model", self._settings.model) if self._settings.model else ()
        result = run(
            [
                "claude",
                "--print",
                # Neither the operator's personal instructions nor the hooks and
                # servers a repository configures take part in a session.
                "--safe-mode",
                "--output-format",
                "json",
                *model,
                "--effort",
                self._settings.effort,
                "--max-budget-usd",
                str(self._settings.budget),
                "--disallowedTools",
                *DENIED,
                *arguments,
            ],
            cwd=tree,
            timeout=self._settings.timeout,
            env=environment(
                "ANTHROPIC_API_KEY",
                "ANTHROPIC_BASE_URL",
                "CLAUDE_CODE_OAUTH_TOKEN",
                "CLAUDE_CONFIG_DIR",
            )
            # The author runs the project's tests, which must not see the login.
            | {"CLAUDE_CODE_SUBPROCESS_ENV_SCRUB": "1"},
            stdin=prompt,
        )
        return _read(result)


def _read(result: Result) -> Session:
    try:
        envelope = json.loads(result.stdout)
    except json.JSONDecodeError:
        envelope = None
    if not isinstance(envelope, dict):
        envelope = {}
    usage = envelope.get("usage") if isinstance(envelope.get("usage"), dict) else {}
    read = [
        usage.get(name)
        for name in ("input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens")
    ]
    structured = envelope.get("structured_output")
    text = json.dumps(structured) if structured is not None else envelope.get("result")
    return Session(
        text=text if isinstance(text, str) else "",
        failure=_failure(result, envelope),
        cost=envelope.get("total_cost_usd"),
        tokens_in=sum(count for count in read if count) if any(read) else None,
        tokens_out=usage.get("output_tokens"),
    )


def _failure(result: Result, envelope: dict[str, Any]) -> str:
    if result.code == 127:
        return "the claude CLI is not installed"
    if result.timed_out:
        return "the claude session ran out of time"
    if envelope.get("api_error") == "no_credential":
        return "the claude CLI is not signed in"
    if not result.ok or envelope.get("is_error"):
        # The envelope's own fields only. Its result text can quote a repository.
        kind = envelope.get("subtype")
        known = isinstance(kind, str) and kind.startswith("error_")
        return f"the claude session failed ({kind})" if known else "the claude session failed"
    return ""
