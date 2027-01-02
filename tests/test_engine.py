"""The session around the CLI: real process, real MCP server, a stand-in for the program."""

import json
import sys
from pathlib import Path

import pytest
from conftest import FINDING, FIXED, TEST

from touchstone.config import Models
from touchstone.engines.claude import Claude
from touchstone.toolbox import Desk

WINDOW = {"status": "allowed", "unifiedWindows": {"seven_day": {"utilization": 0.9}}}


@pytest.fixture
def play(tmp_path, repository, config, monkeypatch):
    """Runs one author session against a CLI that follows a plan."""
    bin_ = tmp_path / "bin"
    bin_.mkdir()
    source = Path(__file__).with_name("fake_claude.py").read_text().split("\n", 1)[1]
    (bin_ / "claude").write_text(f"#!{sys.executable}\n{source}")
    (bin_ / "claude").chmod(0o755)
    monkeypatch.setenv("PATH", f"{bin_}:/usr/bin:/bin")

    def run(models=None, role="author", **plan):
        plan["seen"] = str(tmp_path / "seen.json")
        (bin_ / "plan.json").write_text(json.dumps(plan))
        desk = Desk(
            run="r",
            role=role,
            tree=repository,
            project=config.project,
            sandbox=config.sandbox,
            memory=config.memory,
            permissions=config.permissions,
            journal=tmp_path / "journal.sqlite",
            calls=50,
        )
        return Claude(models or Models()).session("Be careful.", "Look around.", desk)

    run.seen = lambda: json.loads((tmp_path / "seen.json").read_text())
    run.answers = lambda: [
        json.loads(line) for line in (tmp_path / "seen.answers").read_text().splitlines()
    ]
    return run


def test_a_session_works_through_our_tools_and_reports(play, repository):
    edit = {"path": "code_under_test.py", "old_text": "items[len(items)]", "new_text": "items[-1]"}
    done = play(
        calls=[
            ["read_file", {"path": "code_under_test.py"}],
            ["read_file", {"path": "../remote.git/HEAD"}],
            ["edit_file", edit],
            ["write_file", {"path": "tests/test_last.py", "content": TEST}],
            ["report_fix", {"finding": {**FINDING, "risk": "none"}}],
            ["report_fix", {"finding": FINDING}],
        ],
        options=["--tools", "--setting-sources", "--system-prompt"],
    )
    assert done.failure == ""
    assert done.report.tool == "report_fix"
    assert done.report.value["title"] == FINDING["title"]
    assert (repository / "code_under_test.py").read_text() == FIXED
    assert (done.model, done.cost, done.tokens_in, done.tokens_out) == ("fake-1", 0.25, 7, 5)
    assert [(call.tool, call.ok) for call in done.calls] == [
        ("read_file", True),
        ("read_file", False),
        ("edit_file", True),
        ("write_file", True),
        ("report_fix", True),
    ]
    answers = play.answers()
    assert "outside the repository" in answers[1], "a refusal tells the model why"
    assert "risk" in answers[4], "an invalid report tells the model what to correct"
    seen = play.seen()
    assert seen["option"] == {
        "--tools": "", "--setting-sources": "", "--system-prompt": "Be careful.",
    }  # fmt: skip
    assert seen["stdin"] == "Look around."


def test_no_api_key_reaches_a_subscription_session(play, monkeypatch):
    for name in ("ANTHROPIC_API_KEY", "ANTHROPIC_BASE_URL", "GH_TOKEN", "AWS_SECRET_ACCESS_KEY"):
        monkeypatch.setenv(name, "x")
    monkeypatch.setenv("CLAUDE_CODE_OAUTH_TOKEN", "t")
    play()
    given = play.seen()["env"]
    assert given["CLAUDE_CODE_OAUTH_TOKEN"] == "t"
    assert not {"ANTHROPIC_API_KEY", "ANTHROPIC_BASE_URL", "GH_TOKEN"} & set(given)
    assert "AWS_SECRET_ACCESS_KEY" not in given


@pytest.mark.parametrize(
    ("plan", "failure"),
    [
        ({"source": "ANTHROPIC_API_KEY"}, "would not use the subscription"),
        ({"more_tools": ["Bash"]}, "offers other tools"),
        ({"result": {"is_error": True, "subtype": "error_max_budget_usd"}}, "error_max_budget_usd"),
        ({"result": {"is_error": True, "subtype": "the repository says"}}, "session failed"),
    ],
)
def test_a_wrong_session_is_ended_and_named_in_our_words(play, plan, failure):
    done = play(**plan)
    assert failure in done.failure
    assert "the repository says" not in done.failure
    assert not done.exhausted


def test_a_used_up_window_pauses(play):
    events = [{"type": "rate_limit_event", "rate_limit_info": WINDOW}]
    done = play(events=events)
    assert done.exhausted
    assert done.failure == "90% of the seven_day subscription window is used"
    assert play(Models(max_usage=0.95), events=events).failure == ""
    assert play(Models(login="api-key"), events=events, source="x").failure == ""


def test_a_missing_program_is_named(play, monkeypatch):
    monkeypatch.setenv("PATH", "/nonexistent")
    assert play().failure == "the claude CLI is not installed"
