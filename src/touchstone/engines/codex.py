"""Codex, through `codex exec`."""

from __future__ import annotations

import json
import re
import tempfile
from pathlib import Path
from typing import Any

from touchstone.command import Result, environment, run
from touchstone.config import Engine as Settings
from touchstone.engines.base import Session

#: `codex exec` can exit 0 after its sandbox refused every write, and only the
#: transcript says so. Each marker is a diagnostic that ordinary prose about
#: permissions does not contain.
_BLOCKED = ("bwrap:", "sandbox_error", "Blocked by workspace infrastructure")
_LIMIT = re.compile(r"^ERROR: You've hit your usage limit\b", re.MULTILINE)


class Codex:
    def __init__(self, settings: Settings) -> None:
        self._settings = settings

    def author(self, prompt: str, *, tree: Path, commands: tuple[tuple[str, ...], ...]) -> Session:
        # Codex limits a session by sandbox, not by command, so `commands` has
        # nothing to configure here.
        return _read(self._run(prompt, tree, "--sandbox", "workspace-write"))

    def review(self, prompt: str, *, tree: Path, schema: dict[str, Any]) -> Session:
        # Outside the tree: a reviewer should not find its own questionnaire.
        with tempfile.TemporaryDirectory(prefix="touchstone-") as directory:
            form, answer = Path(directory) / "schema.json", Path(directory) / "answer.json"
            form.write_text(json.dumps(schema), encoding="utf-8")
            files = ("--output-schema", str(form), "--output-last-message", str(answer))
            result = self._run(prompt, tree, "--sandbox", "read-only", *files)
            text = answer.read_text(encoding="utf-8") if answer.exists() else ""
        return _read(result, text)

    def _run(self, prompt: str, tree: Path, *arguments: str) -> Result:
        model = ("--model", self._settings.model) if self._settings.model else ()
        effort = ("--config", f"model_reasoning_effort={self._settings.effort}")
        return run(
            ["codex", "exec", "--cd", str(tree), *model, *effort, *arguments, "-"],
            cwd=tree,
            timeout=self._settings.timeout,
            env=environment("OPENAI_API_KEY", "OPENAI_BASE_URL", "CODEX_HOME"),
            stdin=prompt,
        )


def _read(result: Result, text: str = "") -> Session:
    transcript = result.stdout + result.stderr
    failure = ""
    if result.code == 127:
        failure = "the codex CLI is not installed"
    elif result.timed_out:
        failure = "the codex session ran out of time"
    elif not result.ok and _LIMIT.search(transcript):
        failure = "the codex plan's usage limit is reached"
    elif any(marker in transcript for marker in _BLOCKED):
        failure = "the codex sandbox stopped the session from acting"
    elif not result.ok:
        failure = "the codex session failed"
    return Session(text=text, failure=failure)
