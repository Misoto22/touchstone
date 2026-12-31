"""Claude Code, through `claude -p`."""

from __future__ import annotations

import json

from touchstone.engines.base import (
    Session,
    blocked_reason,
    engine_environment,
    failed_limit,
    keep,
)
from touchstone.execution import Executor


class ClaudeEngine:
    name = "claude"
    #: Reports `total_cost_usd`, and `--max-budget-usd` enforces a ceiling.
    reports_cost = True
    #: Takes a per-path deny list, so the harness is unreachable at the
    #: permission layer rather than only checked afterwards.
    enforces_paths = True

    def __init__(self, config, executor: Executor, engine=None) -> None:  # type: ignore[no-untyped-def]
        self._config = config
        # Which member of the engine pool this instance speaks for. A Loop that
        # names one gets its own model, endpoint, and credential variable; the
        # unnamed engine is what every other Loop keeps running on.
        self._engine = engine if engine is not None else config.engine
        self._exec = executor

    def _settings(self, denied: tuple[str, ...]) -> str:
        """A settings file denying every protected path, written where the session runs."""
        rules: list[str] = []
        for path in denied:
            pattern = f"./{path.rstrip('/')}/**" if path.endswith("/") else f"./{path}"
            rules += [f"Edit({pattern})", f"Write({pattern})"]
        # Publishing belongs to the loop, which is the only thing that knows the
        # risk class. A session able to push would route around its own review.
        rules += [
            "Bash(git push:*)",
            "Bash(git commit:*)",
            "Bash(gh pr:*)",
            "Bash(gh api:*)",
            "Bash(op:*)",
            "Read(./.env)",
            "Read(./.env.*)",
        ]
        return json.dumps({"permissions": {"deny": rules}})

    def _model_environment(self) -> dict[str, str] | None:
        """The environment for a model call, when this executor can replace one.

        Over ssh it cannot: assignments would be appended to the remote command,
        overriding the configured remote `PATH` and `HOME` and putting a local
        API key on a remote command line. The remote environment is configured
        by `execution.ssh.env`, which is where an ssh installation's credentials
        already belong.
        """
        if not self._exec.replaces_environment:
            return None
        return engine_environment(
            self.name,
            base_url=self._engine.base_url,
            api_key_env=self._engine.api_key_env,
        )

    def author(
        self, brief: str, *, worktree: str, denied: tuple[str, ...], model: str = ""
    ) -> Session:
        settings_path = f"{worktree}/.harness-settings.json"
        self._exec.write_text(settings_path, self._settings(denied))

        argv = [
            "claude",
            "-p",
            "--model",
            model or self._engine.model,
            "--effort",
            self._engine.audit_effort,
            "--max-budget-usd",
            str(self._engine.budget.audit),
            # On the audit and deliberately not on the review: an audit that
            # degrades still produces a finding a person can read, while a
            # review that degrades has quietly changed who approves an
            # unattended production merge.
            "--fallback-model",
            "sonnet",
            "--permission-mode",
            "acceptEdits",
            "--settings",
            settings_path,
            "--output-format",
            "json",
            *self._engine.extra_args,
            brief,
        ]
        result = self._exec.run(
            argv,
            cwd=worktree,
            timeout=self._engine.timeout_seconds,
            env=self._model_environment(),
        )
        self._exec.run(["rm", "-f", settings_path], timeout=30)
        transcript = result.stdout + result.stderr
        keep(self._config.state_dir, "engine-author.log", transcript)
        blocked = _signed_out(result.stdout) or blocked_reason(transcript)
        cost, _ = _payload(result.stdout)
        return Session(
            blocked=blocked,
            ok=result.ok and blocked is None,
            text=result.stdout,
            cost=cost,
            timed_out=result.timed_out,
            detail=blocked or result.tail(),
            limited=failed_limit(result.ok, transcript),
        )

    def review(self, brief: str, *, worktree: str, schema: dict, model: str = "") -> Session:
        argv = [
            "claude",
            "-p",
            "--model",
            model or self._engine.model,
            "--effort",
            self._engine.review_effort,
            "--max-budget-usd",
            str(self._engine.budget.review),
            "--json-schema",
            json.dumps(schema),
            # `--allowedTools` is variadic and must never be the last flag
            # before the prompt, or it swallows the prompt as another tool name.
            "--allowedTools",
            "Read,Grep,Glob",
            "--output-format",
            "json",
            *self._engine.extra_args,
            brief,
        ]
        result = self._exec.run(
            argv,
            cwd=worktree,
            timeout=self._engine.timeout_seconds,
            env=self._model_environment(),
        )
        cost, text = _payload(result.stdout)
        blocked = _signed_out(result.stdout)
        return Session(
            blocked=blocked,
            ok=result.ok and blocked is None and bool(text.strip()),
            text=text,
            cost=cost,
            timed_out=result.timed_out,
            detail=result.tail() if not result.ok else "",
            limited=failed_limit(result.ok, result.stdout + result.stderr),
        )

    def __repr__(self) -> str:  # pragma: no cover - debugging aid
        return f"ClaudeEngine(model={self._engine.model!r}, at={self._exec.where!r})"


def _signed_out(raw: str) -> str | None:
    """A fixed phrase when the CLI had no credential, since that has one remedy.

    Read from the envelope's own field. The result text beside it is written by
    a model whenever a session does run, so it proves nothing.
    """
    try:
        payload = json.loads(raw)
    except (json.JSONDecodeError, TypeError):
        return None
    if isinstance(payload, dict) and payload.get("api_error") == "no_credential":
        return "the claude CLI is not signed in"
    return None


def _payload(raw: str) -> tuple[float | None, str]:
    """`(cost, result)` from a `--output-format json` envelope.

    Tolerant on purpose. A malformed envelope means the caller gets no cost and
    an empty result, which every caller already treats as a failure — raising
    here would turn a reporting problem into a lost run.
    """
    try:
        payload = json.loads(raw)
    except (json.JSONDecodeError, TypeError):
        return (None, "")
    if not isinstance(payload, dict):
        return (None, "")
    cost = payload.get("total_cost_usd")
    return (cost if isinstance(cost, int | float) else None, str(payload.get("result", "")))
