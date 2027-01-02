"""A real repository with a real remote, and stand-ins for the model and GitHub."""

import subprocess
import sys
from collections.abc import Callable
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

import pytest

from touchstone.audit import Audit
from touchstone.config import Config
from touchstone.conversation import Check, Comment, Conversation, Update
from touchstone.coverage import Coverage
from touchstone.engines import Session
from touchstone.journal import Journal, Known
from touchstone.memory import Memory
from touchstone.permissions import Actor
from touchstone.records import Call, Finding, Review
from touchstone.sandbox import Sandbox
from touchstone.steps.tools import Tools
from touchstone.toolbox import Desk, Toolbox
from touchstone.workspace import Workspace

CODE = "def last(items):\n    return items[len(items)]\n"
FIXED = "def last(items):\n    return items[-1]\n"
TEST = (
    "import unittest\n\nfrom code_under_test import last\n\n\n"
    "class Last(unittest.TestCase):\n"
    "    def test_last(self):\n        self.assertEqual(last([1, 2]), 2)\n"
)
GOOD = {"code_under_test.py": FIXED, "tests/test_last.py": TEST}
FINDING = {
    "title": "last() reads past the end",
    "summary": "last() used the length as an index. It now takes the last item.",
    "rationale": "Every call raises IndexError.",
    "risk": "low",
    "commit_subject": "fix: return the last item",
    "tests": ["tests/test_last.py"],
}


@pytest.fixture(autouse=True)
def _no_keychain(monkeypatch):
    """The one of whoever runs the tests is not asked for anything."""
    monkeypatch.setattr("touchstone.studios.keys._SECURITY", "/usr/bin/false")


def git(cwd: Path, *arguments: str) -> str:
    identity = ("-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false")
    done = subprocess.run(
        ["git", *identity, *arguments], cwd=cwd, check=True, capture_output=True, text=True
    )
    return done.stdout.strip()


Script = Callable[[Toolbox], object]


def submit(**changes: Any) -> Script:
    return lambda box: box.call("report_fix", finding=Finding.model_validate(FINDING | changes))


def fix(files: dict[str, str] | None = None, **changes: Any) -> Script:
    """A session that leaves these files behind and reports the finding."""

    def work(box: Toolbox) -> None:
        write(box._root, GOOD if files is None else files)
        submit(**changes)(box)

    return work


def verdict(answer: str, reason: str = "Correct and tested.", fixable: bool = False) -> Script:
    review = Review(verdict=answer, reason=reason, fixable=fixable)
    return lambda box: box.call("report_verdict", review=review)


@dataclass
class Model:
    """An engine whose sessions are functions over the real tools.

    Each role plays its scripts in order and repeats the last one.
    """

    author: list[Script] = field(default_factory=lambda: [fix()])
    reviewer: list[Script] = field(default_factory=lambda: [verdict("approve")])
    scout: list[Script] = field(default_factory=list)
    #: Sessions that end this way instead of working, in order.
    failures: list[Session] = field(default_factory=list)
    tasks: list[tuple[str, str]] = field(default_factory=list)
    seen: list[str] = field(default_factory=list)

    def session(self, instructions: str, task: str, desk: Desk) -> Session:
        if self.failures:
            return self.failures.pop(0)
        turn = sum(role == desk.role for role, _ in self.tasks)
        self.tasks.append((desk.role, task))
        calls: list[Call] = []
        box = Toolbox(desk, calls.append)
        self.seen.append((desk.tree / "code_under_test.py").read_text())
        scripts = getattr(self, desk.role)
        scripts[min(turn, len(scripts) - 1)](box)
        return Session(
            report=box.report,
            model="stand-in",
            cost=0.5,
            tokens_in=10,
            tokens_out=5,
            calls=tuple(calls),
        )

    def roles(self) -> list[str]:
        return [role for role, _ in self.tasks]


@dataclass
class Forge:
    pulls: list[dict[str, Any]] = field(default_factory=list)
    remote: Path | None = None
    fail_open: bool = False
    news: tuple[Known, ...] = ()
    failing: tuple[Check, ...] = ()
    account: str = "owner"
    said: list[str] = field(default_factory=list)
    levels: dict[str, str] = field(default_factory=lambda: {"owner": "admin", "guest": "read"})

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
            "updated_at": "2027-01-01T00:00:00Z",
            "mergeable_state": "clean",
        }
        self.pulls.append(pull)
        return pull

    def pull(self, number: int) -> dict[str, Any]:
        return self.pulls[number - 1]

    def ready(self, number: int) -> None:
        self.pulls[number - 1]["draft"] = False

    def close(self, number: int) -> None:
        self.pulls[number - 1]["state"] = "closed"

    def merge(self, number: int, head: str) -> None:
        assert self.pulls[number - 1]["head"]["sha"] == head
        self.pulls[number - 1]["state"] = "merged"

    def login(self) -> str:
        return self.account

    def level(self, login: str) -> str:
        return self.levels.get(login, "")

    def conversation(self, number: int) -> Conversation:
        pull = self.pulls[number - 1]
        pull["head"]["sha"] = git(self.remote, "rev-parse", pull["branch"])
        base = git(self.remote, "merge-base", "main", pull["branch"])
        log = git(self.remote, "log", "--format=%ae", f"main..{pull['branch']}")
        usual = {"comments": (), "failing": (), "running": False, "passed": True}
        return Conversation(
            number=number,
            url=pull["html_url"],
            branch=pull["branch"],
            open=pull["state"] == "open",
            draft=pull["draft"],
            foreign=False,
            head=pull["head"]["sha"],
            base=base,
            committers=frozenset(log.split()),
            body=pull["body"],
            **{key: type(value)(pull.get(key, value)) for key, value in usual.items()},
        )

    def broken(self, commit: str) -> tuple[Check, ...]:
        return self.failing

    def log(self, check: Check) -> str | None:
        return None if check.name == "never ran" else f"the log of {check.name}"

    def updates(self) -> tuple[Update, ...]:
        return tuple(
            Update(number, pull["title"], pull["html_url"], pull["created_at"], pull["pressing"])
            for number, pull in enumerate(self.pulls, 1)
            if "pressing" in pull and pull["state"] == "open"
        )

    def comment(self, number: int, body: str) -> None:
        said = Comment(f"own-{len(self.said)}", "owner", body, person=True, own=True)
        self.said.append(body)
        self.pulls[number - 1].setdefault("comments", []).append(said)

    def unready(self, number: int) -> None:
        self.pulls[number - 1]["draft"] = True

    def findings(self, known: tuple[Known, ...]) -> tuple[Known, ...]:
        return self.news


def write(tree: Path, files: dict[str, str]) -> None:
    for name, text in files.items():
        (tree / name).parent.mkdir(parents=True, exist_ok=True)
        (tree / name).write_text(text)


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
            "sandbox": {"kind": "host"},
            "loop": {"audit": {"focus": "Wrong results."}},
        }
    )


@pytest.fixture(autouse=True)
def own_home(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    """What this machine keeps about its real projects has no say in a test."""
    monkeypatch.setenv("XDG_STATE_HOME", str(tmp_path / "states"))
    monkeypatch.setenv("XDG_CONFIG_HOME", str(tmp_path / "settings"))


@pytest.fixture
def model() -> Model:
    return Model()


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
        workspace=Workspace(repository, "main", state / "trees"),
        engine=model,
        forge=Forge(remote=remote),
        journal=Journal(state / "journal.sqlite"),
        memory=Memory(state / "journal.sqlite", config.memory),
        sandbox=Sandbox(config.sandbox),
        coverage=Coverage(state / "journal.sqlite"),
        audit=Audit(state / "journal.sqlite"),
        actor=Actor(channel="terminal", name="somebody"),
    )
