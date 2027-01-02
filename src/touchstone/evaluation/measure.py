"""Run cases through the real steps with the real model, and count.

The steps, tools and sandbox are the ones a run uses. Only GitHub is left out,
since nothing is published.
"""

import json
import sys
import tempfile
from collections.abc import Iterator
from contextlib import contextmanager
from pathlib import Path
from typing import Any

from touchstone import __version__, briefs, graph
from touchstone.audit import Audit
from touchstone.command import run
from touchstone.config import Config, Models
from touchstone.coverage import Coverage
from touchstone.engines import Engine
from touchstone.evaluation.cases import RepairCase, ReviewCase, repair_cases, review_cases
from touchstone.journal import Journal, Known
from touchstone.memory import Memory
from touchstone.permissions import Actor
from touchstone.records import Candidate, Finding, Proof, Record
from touchstone.sandbox import Sandbox
from touchstone.steps.review import review
from touchstone.steps.tools import State, Tools
from touchstone.workspace import Workspace

IMAGE = "python:3.15-slim"
_LOOP = "case"
_RUNNER = (
    "import sys, unittest\n"
    "sys.path.insert(0, 'src')\n"
    "names = [a.removesuffix('.py').replace('/', '.') for a in sys.argv[1:]]\n"
    "argv = ['tests', *names] if names else ['tests', 'discover', '-s', 'tests', '-t', '.']\n"
    "unittest.main(module=None, argv=argv)\n"
)


class Trial(Record):
    """One case, tried once."""

    case: str
    passed: bool
    answer: str
    detail: str
    seconds: float
    #: `None` when any session's price is unknown.
    cost: float | None
    tokens: int


class Nowhere:
    """Stands in for GitHub. A rehearsal only asks it for old findings."""

    def findings(self, known: tuple[Known, ...]) -> tuple[Known, ...]:
        return ()


def measure(
    kind: str,
    engine: Engine,
    models: Models,
    sandbox: str,
    home: Path,
    *,
    only: tuple[str, ...] = (),
    trials: int = 1,
) -> Iterator[Trial]:
    """Try each case, in repositories built under `home`.

    A session that fails counts as a wrong answer.
    """
    cases = review_cases() if kind == "review" else repair_cases()
    unknown = set(only) - {case.id for case in cases}
    if unknown:
        raise ValueError(f"there is no case {', '.join(sorted(unknown))}")
    for case in cases:
        if only and case.id not in only:
            continue
        for _ in range(trials):
            if isinstance(case, ReviewCase):
                yield _review(case, engine, models, sandbox, home)
            else:
                yield _repair(case, engine, models, sandbox, home)


def report(kind: str, models: Models, trials: list[Trial]) -> dict[str, Any]:
    """What was measured, with what it depends on."""
    roles = ("reviewer",) if kind == "review" else ("scout", "author", "reviewer")
    return {
        "kind": kind,
        "touchstone": __version__,
        "models": models.model_dump(mode="json"),
        "briefs": {role: briefs.digest(briefs.text(role)) for role in roles},
        "passed": sum(trial.passed for trial in trials),
        "tried": len(trials),
        "cost": None
        if any(trial.cost is None for trial in trials)
        else round(sum(trial.cost or 0 for trial in trials), 4),
        "tokens": sum(trial.tokens for trial in trials),
        "trials": [trial.model_dump(mode="json") for trial in trials],
    }


def compare(before: dict[str, Any], after: dict[str, Any]) -> list[str]:
    """Cases that pass more or less often than in an earlier report."""
    old, new = _rates(before), _rates(after)
    lines = []
    for case in sorted(old.keys() & new.keys()):
        if old[case] != new[case]:
            word = "better" if new[case] > old[case] else "WORSE"
            lines.append(f"{word}: {case} {old[case]:.0%} -> {new[case]:.0%}")
    return lines


def _rates(report: dict[str, Any]) -> dict[str, float]:
    found: dict[str, list[bool]] = {}
    for trial in report["trials"]:
        found.setdefault(trial["case"], []).append(trial["passed"])
    return {case: sum(passed) / len(passed) for case, passed in found.items()}


def _review(case: ReviewCase, engine: Engine, models: Models, sandbox: str, home: Path) -> Trial:
    with _bench(case.before, "Review one change.", engine, models, sandbox, home) as (tools, base):
        with tools.workspace.tree(base) as tree:
            _write(tree, case.changed)
            candidate = tools.workspace.capture(tree, base)
        assert candidate is not None
        finding = Finding(
            title=case.title,
            summary=case.summary,
            rationale=case.summary,
            risk="low",
            commit_subject=case.title[:72],
        )
        proof = Proof(outcome="unproven", detail="this evaluation does not run the tests")
        state = State(
            run="review",
            loop=_LOOP,
            attempt=1,
            finding=finding.model_dump(mode="json"),
            candidate=candidate.model_dump(mode="json"),
            proof=proof.model_dump(mode="json"),
        )
        tools.journal.start("review", _LOOP)
        work = graph.recorded(tools, "review", review)
        answer = work(state).get("review") or {}
        verdict = answer.get("verdict", "no verdict")
        return _trial(tools, case.id, verdict == case.expected, verdict, answer.get("reason", ""))


def _repair(case: RepairCase, engine: Engine, models: Models, sandbox: str, home: Path) -> Trial:
    files = {**case.files, "run_tests.py": _RUNNER, "tests/__init__.py": ""}
    with _bench(files, case.focus, engine, models, sandbox, home) as (tools, _):
        tools.journal.start("repair", _LOOP)
        state = graph.build(tools).invoke(
            State(run="repair", loop=_LOOP, rehearsal=True), {"recursion_limit": 60}
        )
        offered = state["outcome"] == "rehearsed"
        if not case.hidden:
            passed = state["outcome"] == "clean"
        else:
            passed = offered and _holds(tools, case, Candidate.model_validate(state["candidate"]))
        return _trial(tools, case.id, passed, state["outcome"], state["detail"])


def _holds(tools: Tools, case: RepairCase, candidate: Candidate) -> bool:
    """Whether the hidden tests pass with the offered change."""
    with tools.workspace.tree(candidate.base, candidate.patch) as tree:
        _write(tree, case.hidden)
        command = (*tools.config.project.test, *case.hidden)
        return tools.sandbox.run(command, tree=tree, timeout=120).ok


def _trial(tools: Tools, case: str, passed: bool, answer: str, detail: str) -> Trial:
    row = tools.journal.runs(1)[0]
    return Trial(
        case=case,
        passed=passed,
        answer=answer,
        detail=detail,
        seconds=round(row["seconds"] or 0, 1),
        cost=row["cost"],
        tokens=(row["tokens_in"] or 0) + (row["tokens_out"] or 0),
    )


@contextmanager
def _bench(
    files: dict[str, str], focus: str, engine: Engine, models: Models, sandbox: str, home: Path
) -> Iterator[tuple[Tools, str]]:
    """A repository with a remote, and the tools to work on it. Gone afterwards."""
    with tempfile.TemporaryDirectory(prefix="case-", dir=home) as directory:
        place = Path(directory)
        remote, repository = place / "remote.git", place / "repository"
        repository.mkdir()
        _git(place, "init", "--quiet", "--bare", "--initial-branch=main", str(remote))
        _git(repository, "init", "--quiet", "--initial-branch=main")
        _git(repository, "remote", "add", "origin", str(remote))
        _write(repository, {**files, ".gitignore": "__pycache__/\n"})
        _git(repository, "add", "--all")
        identity = ("-c", "user.name=case", "-c", "user.email=case@example.invalid")
        _git(repository, *identity, "commit", "--quiet", "--message=Start")
        _git(repository, "push", "--quiet", "origin", "main")

        python = sys.executable if sandbox == "host" else "python"
        config = Config.model_validate(
            {
                "version": 3,
                "project": {"repository": "case/case", "test": [python, "run_tests.py"]},
                "sandbox": {"kind": sandbox, "image": IMAGE},
                "model": models.model_dump(),
                "loop": {_LOOP: {"focus": focus}},
            }
        )
        journal = Journal(place / "state" / "journal.sqlite")
        workspace = Workspace(repository, "main", place / "trees")
        tools = Tools(
            config=config,
            workspace=workspace,
            engine=engine,
            forge=Nowhere(),  # type: ignore[arg-type]
            journal=journal,
            memory=Memory(journal.path, config.memory),
            sandbox=Sandbox(config.sandbox),
            coverage=Coverage(journal.path),
            audit=Audit(journal.path),
            actor=Actor(channel="unattended", name="evaluation"),
        )
        yield tools, workspace.fetch()


def _write(tree: Path, files: dict[str, str]) -> None:
    for name, text in files.items():
        target = tree / name
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(text.removeprefix("\n"), encoding="utf-8")


def _git(cwd: Path, *arguments: str) -> None:
    result = run(["git", "-c", "commit.gpgsign=false", *arguments], cwd=cwd)
    if not result.ok:
        raise RuntimeError(f"git could not prepare a case: {result.tail()}")


def save(path: Path, measured: dict[str, Any]) -> None:
    path.write_text(json.dumps(measured, indent=2) + "\n", encoding="utf-8")
