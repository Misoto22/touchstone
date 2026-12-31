"""A real repository with a real remote, and stand-ins for the model and GitHub."""

from __future__ import annotations

import json
import subprocess
import sys
from collections.abc import Callable
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

import pytest

from touchstone.config import Config
from touchstone.engines.base import Session
from touchstone.journal import Journal
from touchstone.steps.propose import ANSWER
from touchstone.steps.tools import Tools
from touchstone.workspace import Workspace

CODE = "def last(items):\n    return items[len(items)]\n"
FIXED = "def last(items):\n    return items[-1]\n"
TEST = (
    "import unittest\n\nfrom code_under_test import last\n\n\n"
    "class Last(unittest.TestCase):\n"
    "    def test_last(self):\n        self.assertEqual(last([1, 2]), 2)\n"
)
FINDING = {
    "status": "proposed",
    "title": "last() reads past the end",
    "summary": "last() used the length as an index. It now takes the last item.",
    "rationale": "Every call raises IndexError.",
    "risk": "low",
    "commit_subject": "fix: return the last item",
    "tests": ["tests/test_last.py"],
}


def git(cwd: Path, *arguments: str) -> str:
    identity = ("-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false")
    done = subprocess.run(
        ["git", *identity, *arguments], cwd=cwd, check=True, capture_output=True, text=True
    )
    return done.stdout.strip()


@dataclass
class Model:
    """An engine whose sessions are functions. Records what it was asked."""

    edit: Callable[[Path], None]
    verdict: dict[str, Any] = field(
        default_factory=lambda: {"verdict": "approve", "reason": "Correct and tested."}
    )
    failure: str = ""
    prompts: list[str] = field(default_factory=list)
    seen: list[str] = field(default_factory=list)

    def author(self, prompt: str, *, tree: Path, commands: Any) -> Session:
        self.prompts.append(prompt)
        self.edit(tree)
        return Session(failure=self.failure, cost=0.5, tokens_in=10, tokens_out=5)

    def review(self, prompt: str, *, tree: Path, schema: dict[str, Any]) -> Session:
        self.prompts.append(prompt)
        self.seen.append((tree / "code_under_test.py").read_text())
        return Session(text=json.dumps(self.verdict), cost=0.25, tokens_in=8, tokens_out=2)


@dataclass
class Forge:
    pulls: list[dict[str, Any]] = field(default_factory=list)
    remote: Path | None = None
    fail_open: bool = False

    def find(self, branch: str) -> dict[str, Any] | None:
        return next((pull for pull in self.pulls if pull["branch"] == branch), None)

    def open(self, *, branch: str, base: str, title: str, body: str, draft: bool) -> dict[str, Any]:
        from touchstone.forge import ForgeError

        if self.fail_open:
            raise ForgeError("gh api failed: offline")
        assert self.remote is not None
        number = len(self.pulls) + 1
        pull = {
            "number": number,
            "html_url": f"https://example.invalid/pull/{number}",
            "state": "open",
            "head": {"sha": git(self.remote, "rev-parse", branch)},
            "branch": branch,
            "title": title,
            "body": body,
            "draft": draft,
        }
        self.pulls.append(pull)
        return pull

    def pull(self, number: int) -> dict[str, Any]:
        return self.pulls[number - 1]

    def ready(self, number: int) -> None:
        self.pulls[number - 1]["draft"] = False

    def close(self, number: int) -> None:
        self.pulls[number - 1]["state"] = "closed"


def write(tree: Path, files: dict[str, str], finding: dict[str, Any] | None = None) -> None:
    for name, text in files.items():
        (tree / name).parent.mkdir(parents=True, exist_ok=True)
        (tree / name).write_text(text)
    if finding is not None:
        (tree / ANSWER).write_text(json.dumps(finding))


def good_fix(tree: Path) -> None:
    write(tree, {"code_under_test.py": FIXED, "tests/test_last.py": TEST}, FINDING)


@pytest.fixture
def remote(tmp_path: Path) -> Path:
    path = tmp_path / "remote.git"
    path.mkdir()
    git(path, "init", "--quiet", "--bare", "--initial-branch=main")
    return path


@pytest.fixture
def repository(tmp_path: Path, remote: Path) -> Path:
    path = tmp_path / "repository"
    path.mkdir()
    git(path, "init", "--quiet", "--initial-branch=main")
    git(path, "remote", "add", "origin", str(remote))
    write(
        path,
        {
            "code_under_test.py": CODE,
            "tests/__init__.py": "",
            "tests/test_other.py": "import unittest\n\n\nclass Other(unittest.TestCase):\n"
            "    def test_true(self):\n        self.assertTrue(True)\n",
            "run_tests.py": "import sys, unittest\n"
            "names = [a[:-3].replace('/', '.') for a in sys.argv[1:]]\n"
            "argv = ['x', *names] if names else ['x', 'discover', '-s', 'tests', '-t', '.']\n"
            "unittest.main(module=None, argv=argv)\n",
            ".gitignore": "__pycache__/\n",
        },
    )
    git(path, "add", "--all")
    git(path, "commit", "--quiet", "--message=start")
    git(path, "push", "--quiet", "origin", "main")
    return path


@pytest.fixture
def config() -> Config:
    return Config.model_validate(
        {
            "version": 3,
            "project": {
                "repository": "someone/project",
                "test": [sys.executable, "run_tests.py"],
            },
            "engine": {"author": {"name": "claude"}},
            "loop": {"audit": {"focus": "Wrong results."}},
        }
    )


@pytest.fixture
def model() -> Model:
    return Model(good_fix)


@pytest.fixture
def tools(
    tmp_path: Path,
    remote: Path,
    repository: Path,
    config: Config,
    model: Model,
    monkeypatch: pytest.MonkeyPatch,
) -> Tools:
    state = tmp_path / "state"
    monkeypatch.setenv("TOUCHSTONE_STATE", str(state))
    return Tools(
        config=config,
        workspace=Workspace(repository, "main"),
        author=model,
        reviewer=model,
        forge=Forge(remote=remote),
        journal=Journal(state / "journal.sqlite"),
    )
