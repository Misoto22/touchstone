"""The real adapters against stand-in `claude` and `codex` programs."""

from __future__ import annotations

import json
import sys

import pytest

from touchstone.config import Engine
from touchstone.engines import build

SCHEMA = {"type": "object"}


@pytest.fixture
def program(tmp_path, monkeypatch):
    """Install a program that records how it was called, then runs `body`."""

    def install(name, body):
        directory = tmp_path / "bin"
        directory.mkdir(exist_ok=True)
        path = directory / name
        record = tmp_path / "call.json"
        path.write_text(
            f"#!{sys.executable}\nimport json, os, sys\n"
            f"call = dict(argv=sys.argv[1:], env=dict(os.environ), stdin=sys.stdin.read())\n"
            f"open({str(record)!r}, 'w').write(json.dumps(call))\n{body}\n"
        )
        path.chmod(0o755)
        monkeypatch.setenv("PATH", str(directory))
        return lambda: json.loads(record.read_text())

    return install


def answer(**fields):
    return f"print({json.dumps(json.dumps(fields))})"


def test_claude_review_returns_the_structured_answer_and_what_it_took(program, tmp_path):
    call = program(
        "claude",
        answer(
            structured_output={"verdict": "approve"},
            total_cost_usd=0.2,
            usage={"input_tokens": 1, "cache_read_input_tokens": 4, "output_tokens": 3},
        ),
    )
    session = build(Engine(name="claude")).review("judge", tree=tmp_path, schema=SCHEMA)
    assert session.ok
    assert json.loads(session.text) == {"verdict": "approve"}
    assert (session.cost, session.tokens_in, session.tokens_out) == (0.2, 5, 3)
    argv = call()["argv"]
    assert argv[argv.index("--tools") + 1] == "Read,Grep,Glob"
    assert call()["stdin"] == "judge"


@pytest.mark.parametrize("kind", ["author", "review"])
def test_claude_sessions_are_shut_off_from_personal_settings_and_other_logins(
    program, tmp_path, monkeypatch, kind
):
    monkeypatch.setenv("GH_TOKEN", "x")
    monkeypatch.setenv("USER", "someone")
    call = program("claude", answer(result="done"))
    engine = build(Engine(name="claude"))
    if kind == "author":
        engine.author("work", tree=tmp_path, commands=(("pytest",),))
    else:
        engine.review("judge", tree=tmp_path, schema=SCHEMA)
    assert "--safe-mode" in call()["argv"]
    assert "GH_TOKEN" not in call()["env"]
    assert call()["env"]["CLAUDE_CODE_SUBPROCESS_ENV_SCRUB"] == "1"
    assert call()["env"]["USER"] == "someone"


@pytest.mark.parametrize(
    ("body", "failure"),
    [
        (answer(api_error="no_credential", is_error=True), "not signed in"),
        (answer(is_error=True, subtype="error_max_budget_usd"), "error_max_budget_usd"),
        (answer(is_error=True, result="secret words"), "the claude session failed"),
        ("sys.exit(1)", "the claude session failed"),
    ],
)
def test_claude_failures_are_named_in_our_words(program, tmp_path, body, failure):
    program("claude", body)
    session = build(Engine(name="claude")).review("judge", tree=tmp_path, schema=SCHEMA)
    assert failure in session.failure
    assert "secret" not in session.failure


def test_a_missing_program_is_named(tmp_path, monkeypatch):
    monkeypatch.setenv("PATH", str(tmp_path))
    for name in ("claude", "codex"):
        session = build(Engine(name=name)).review("judge", tree=tmp_path, schema=SCHEMA)
        assert session.failure == f"the {name} CLI is not installed"


def test_codex_review_reads_the_answer_file(program, tmp_path):
    call = program(
        "codex",
        "path = sys.argv[sys.argv.index('--output-last-message') + 1]\n"
        "open(path, 'w').write('{\"verdict\": \"reject\"}')",
    )
    session = build(Engine(name="codex")).review("judge", tree=tmp_path, schema=SCHEMA)
    assert session.ok
    assert json.loads(session.text) == {"verdict": "reject"}
    assert call()["argv"][call()["argv"].index("--sandbox") + 1] == "read-only"


@pytest.mark.parametrize(
    ("body", "failure"),
    [
        ("print('bwrap: no namespace', file=sys.stderr)", "sandbox stopped"),
        ('print("ERROR: You\'ve hit your usage limit."); sys.exit(1)', "usage limit"),
    ],
)
def test_codex_failures_behind_a_quiet_exit_are_seen(program, tmp_path, body, failure):
    program("codex", body)
    session = build(Engine(name="codex")).author("work", tree=tmp_path, commands=())
    assert failure in session.failure


def test_a_session_that_never_ends_is_stopped(program, tmp_path):
    program("claude", "import time; time.sleep(60)")
    session = build(Engine(name="claude", timeout=1)).review("j", tree=tmp_path, schema=SCHEMA)
    assert "ran out of time" in session.failure
