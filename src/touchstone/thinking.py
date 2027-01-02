"""One question to a model that has no tools, and whose answer has a form.

What it is told was written by others too. It can do nothing but answer, and only in that form.
"""

import json
import tempfile
from collections.abc import Mapping
from pathlib import Path
from typing import Any

from touchstone import choices
from touchstone.command import environment, run
from touchstone.config import ConfigError
from touchstone.engines.claude import login
from touchstone.prices import Tokens
from touchstone.sandbox import CLIENT


def think(
    task: str,
    *,
    brief: str,
    form: Mapping[str, Any],
    model: str,
    budget: float,
    timeout: float,
    effort: str = "",
) -> tuple[Any, Tokens]:
    """The answer, or nothing where there is none, and what it took."""
    with tempfile.TemporaryDirectory(prefix="touchstone-thinking-") as empty:
        result = run(
            [
                *("claude", "--print", "--output-format", "json", "--model", model),
                *(("--effort", effort) if effort else ()),
                *("--max-budget-usd", f"{budget:g}"),
                *("--system-prompt", brief, "--json-schema", json.dumps(form)),
                *("--tools", "", "--setting-sources", "", "--no-session-persistence"),
                "--strict-mcp-config",
            ],
            cwd=Path(empty),
            timeout=timeout,
            env=environment(*CLIENT)
            | login(choices.home())
            | {"CLAUDE_CODE_DISABLE_AUTO_MEMORY": "1", "ENABLE_CLAUDEAI_MCP_SERVERS": "false"},
            stdin=task,
        )
    try:
        told = json.loads(result.stdout)
    except ValueError:
        raise ConfigError("the model did not answer") from None
    usage = told.get("usage") or {}
    tokens = Tokens(
        fresh=usage.get("input_tokens") or 0,
        cached=usage.get("cache_read_input_tokens") or 0,
        written=usage.get("cache_creation_input_tokens") or 0,
        out=usage.get("output_tokens") or 0,
    )
    return None if told.get("is_error") else told.get("structured_output"), tokens
