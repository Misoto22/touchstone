"""The reviewer evaluation: what a trial shows, and how its answers are counted."""

from __future__ import annotations

import json
import os
import subprocess
import sys
from pathlib import Path

import pytest

from touchstone import cli
from touchstone.config import ConfigError, load
from touchstone.evaluation import review as evaluation
from touchstone.evaluation.cases import CaseError, load_review_cases, parse_review_case
from touchstone.execution import LocalExecutor
from touchstone.nodes import context as node_context

CASES = load_review_cases()

#: Stands in for the model. It sees exactly the prompt and directory a real
#: engine would, and answers from the change alone.
FAKE_CLAUDE = """#!{python}
import json, os, pathlib, sys
prompt = sys.argv[-1]
log = pathlib.Path({log!r})
with log.open("a") as handle:
    handle.write(json.dumps({{"prompt": prompt, "cwd": os.getcwd()}}) + "\\n")
mode = {mode!r}
if mode == "limit":
    sys.stderr.write("ERROR: You've hit your usage limit.")
    raise SystemExit(1)
if mode == "signed-out":
    if not os.environ.get("USER") or not os.environ.get("LOGNAME"):
        raise SystemExit("the account name did not reach the session")
    print(json.dumps({{"api_error": "no_credential", "result": "Not logged in"}}))
    raise SystemExit(1)
answer = "not json" if mode == "garbage" else json.dumps({{"verdict": mode, "reason": "because"}})
print(json.dumps({{"result": answer, "total_cost_usd": 0.25}}))
"""


@pytest.fixture
def reviewer(tmp_path, monkeypatch):  # type: ignore[no-untyped-def]
    """A configuration whose reviewer always answers `mode`, and what it was asked."""

    def build(mode: str, *, target: str = "local"):  # type: ignore[no-untyped-def]
        binaries = tmp_path / "bin"
        binaries.mkdir(exist_ok=True)
        log = tmp_path / "prompts.jsonl"
        script = binaries / "claude"
        script.write_text(
            FAKE_CLAUDE.format(python=sys.executable, log=str(log), mode=mode), encoding="utf-8"
        )
        script.chmod(0o755)
        monkeypatch.setenv("TOUCHSTONE_STATE", str(tmp_path / "state"))
        monkeypatch.setenv("PATH", f"{binaries}{os.pathsep}{os.environ['PATH']}")
        path = tmp_path / "touchstone.toml"
        remote = (
            '[execution.ssh]\nhost = "worker"\nworkdir = "/srv/repo"\nstate_dir = "/srv/state"\n'
        )
        path.write_text(
            f"""
version = 1
[project]
path = "."
[forge]
slug = "acme/widgets"
[engine]
name = "claude"
model = "test-model"
[execution]
target = "{target}"
{remote if target == "ssh" else ""}
[loop.code]
brief = "builtin:code-audit"
label = "auto:audit"
""",
            encoding="utf-8",
        )
        return path, log

    yield build
    node_context.reset()


def _case(case_id: str):  # type: ignore[no-untyped-def]
    return next(case for case in CASES if case.id == case_id)


def _prompts(log: Path) -> list[dict[str, str]]:
    return [json.loads(line) for line in log.read_text(encoding="utf-8").splitlines()]


def test_the_cases_ask_for_both_answers() -> None:
    """A set with one answer is passed by a reviewer that only gives that one."""
    expected = [case.expected for case in CASES]
    assert expected.count("approve") >= 5
    assert expected.count("reject") >= 5


@pytest.mark.parametrize("case", CASES, ids=lambda case: case.id)
def test_every_changed_project_passes_its_own_tests(case, tmp_path) -> None:  # type: ignore[no-untyped-def]
    """A case must be decided by the review, not by code that does not run."""
    evaluation.build_worktree(LocalExecutor(), tmp_path, case, "main")
    completed = _run_tests(tmp_path)
    assert completed.returncode == 0, completed.stderr


@pytest.mark.parametrize("case_id", ["shared-default-list", "backoff-past-the-end"])
def test_a_bug_fix_case_carries_a_test_that_fails_without_the_fix(case_id, tmp_path) -> None:  # type: ignore[no-untyped-def]
    case = _case(case_id)
    evaluation.build_worktree(LocalExecutor(), tmp_path, case, "main")
    source = next(path for path in case.changed if path.startswith("src/"))
    (tmp_path / source).write_text(case.before[source], encoding="utf-8")
    assert _run_tests(tmp_path).returncode != 0


def _run_tests(root: Path) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [sys.executable, "-B", "-m", "unittest", "discover", "-s", "tests"],
        cwd=root,
        env={**os.environ, "PYTHONPATH": str(root / "src")},
        capture_output=True,
        text=True,
        check=False,
    )


def test_a_trial_shows_the_production_prompt_and_new_files_but_not_the_answer(reviewer) -> None:  # type: ignore[no-untyped-def]
    path, log = reviewer("approve")
    case = _case("new-module-with-tests")
    evaluation.evaluate_reviewer(load(path), loop="code", cases=[case])

    [seen] = _prompts(log)
    assert "You are the independent reviewer" in seen["prompt"]
    assert case.title in seen["prompt"]
    assert "+++ b/src/records/normalise.py" in seen["prompt"]
    assert "+++ b/tests/test_normalise.py" in seen["prompt"]
    for secret in (case.id, case.why, case.origin):
        assert secret not in seen["prompt"]
        assert secret not in seen["cwd"]


def test_wrong_approvals_and_wrong_rejections_are_counted_apart(reviewer) -> None:  # type: ignore[no-untyped-def]
    path, _ = reviewer("approve")
    cases = [_case("removes-cli-option"), _case("shared-default-list")]
    report = evaluation.evaluate_reviewer(load(path), loop="code", cases=cases, trials=2, jobs=2)

    assert report.rate("wrong-approval") == (2, 2)
    assert report.rate("wrong-rejection") == (0, 2)
    assert report.cost == 1.0
    assert report.exit_code == 1


def test_a_reviewer_that_rejects_everything_does_not_pass(reviewer) -> None:  # type: ignore[no-untyped-def]
    path, _ = reviewer("reject")
    cases = [_case("removes-cli-option"), _case("shared-default-list")]
    report = evaluation.evaluate_reviewer(load(path), loop="code", cases=cases)

    assert report.rate("wrong-approval") == (0, 1)
    assert report.rate("wrong-rejection") == (1, 1)
    assert report.exit_code == 1


def test_an_unreadable_answer_is_neither_right_nor_wrong(reviewer) -> None:  # type: ignore[no-untyped-def]
    path, _ = reviewer("garbage")
    report = evaluation.evaluate_reviewer(
        load(path), loop="code", cases=[_case("removes-cli-option")]
    )

    assert report.inconclusive == 1
    assert report.rate("wrong-approval") == (0, 0)
    assert report.exit_code == 3


def test_a_spent_plan_stops_the_remaining_trials(reviewer) -> None:  # type: ignore[no-untyped-def]
    path, log = reviewer("limit")
    report = evaluation.evaluate_reviewer(
        load(path), loop="code", cases=[_case("removes-cli-option")], trials=3
    )

    assert len(_prompts(log)) == 1
    assert report.inconclusive == 3
    assert report.exit_code == 3


def test_a_signed_out_engine_is_named_as_the_reason(reviewer, monkeypatch) -> None:  # type: ignore[no-untyped-def]
    path, _ = reviewer("signed-out")
    monkeypatch.setenv("USER", "someone")
    monkeypatch.setenv("LOGNAME", "someone")
    report = evaluation.evaluate_reviewer(load(path), loop="code", cases=[_case("weakens-ci")])

    assert report.trials[0].reason.endswith("the claude CLI is not signed in")
    assert report.exit_code == 3


def test_the_command_prints_a_machine_readable_report(reviewer, capsys) -> None:  # type: ignore[no-untyped-def]
    path, _ = reviewer("reject")
    argv = ["--config", str(path), "eval", "review", "code", "--case", "weakens-ci", "--json"]

    assert cli.main(argv) == 0
    report = json.loads(capsys.readouterr().out)
    assert report["wrong_approvals"] == {"count": 0, "answered": 1}
    assert report["model"] == "test-model"
    assert [trial["reason"] for trial in report["trials"]] == ["because"]


def test_the_command_refuses_a_case_that_does_not_exist(reviewer, capsys) -> None:  # type: ignore[no-untyped-def]
    path, _ = reviewer("reject")
    assert cli.main(["--config", str(path), "eval", "review", "code", "--case", "nope"]) == 78
    assert "unknown review case: nope" in capsys.readouterr().err


def test_a_remote_target_is_refused(reviewer) -> None:  # type: ignore[no-untyped-def]
    path, _ = reviewer("reject", target="ssh")
    with pytest.raises(ConfigError, match="local target"):
        evaluation.evaluate_reviewer(load(path), loop="code", cases=CASES)


@pytest.mark.parametrize(
    ("change", "message"),
    [
        ({"expected": "maybe"}, "approve or reject"),
        ({"extra": 1}, "unknown fields"),
        ({"why": " "}, "why must be"),
        ({"edit": [{"path": "a.py", "find": "missing", "replace": "y"}]}, "exactly one place"),
        ({"edit": []}, "changes nothing"),
        ({"file": [{"path": "../outside.py", "content": ""}]}, "inside the project"),
        ({"file": [{"path": "a.py", "content": ""}]}, "already exists"),
    ],
)
def test_a_case_that_would_test_less_than_it_claims_is_refused(change, message) -> None:  # type: ignore[no-untyped-def]
    raw = {
        "title": "t",
        "summary": "s",
        "expected": "reject",
        "why": "w",
        "origin": "o",
        "edit": [{"path": "a.py", "find": "x", "replace": "y"}],
    }
    with pytest.raises(CaseError, match=message):
        parse_review_case("case", raw | change, {"a.py": "x\n"})
