"""Grade the independent reviewer on changes whose right answer is known.

The reviewer is the last thing between a model's diff and an unattended merge,
and nothing said how often it was wrong. Each trial builds a throwaway
repository, applies one change the way an author session leaves it, and calls
the same `nodes.review.run` a real run calls. An evaluation with a prompt of its
own would grade that prompt.
"""

from __future__ import annotations

import contextvars
import datetime as dt
import hashlib
import statistics
import tempfile
import time
from collections.abc import Sequence
from concurrent.futures import ThreadPoolExecutor
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any, Literal

from touchstone import __version__, cooldown
from touchstone.config import Config, ConfigError
from touchstone.evaluation.cases import ReviewCase
from touchstone.nodes import context as node_context
from touchstone.nodes import review

Grade = Literal["right", "wrong-approval", "wrong-rejection", "inconclusive"]


class EvaluationError(RuntimeError):
    """The evaluation could not set up a trial. Not an answer about the reviewer."""


@dataclass(frozen=True, slots=True)
class Trial:
    case: str
    expected: str
    verdict: str
    grade: Grade
    reason: str
    seconds: float
    #: `None` when the engine does not report cost. Not zero.
    cost: float | None


@dataclass(frozen=True, slots=True)
class Report:
    touchstone: str
    engine: str
    model: str
    #: Changes whenever the review brief does, so two reports can be compared
    #: without guessing whether they graded the same instructions.
    brief: str
    #: The project's own rules are not given to the reviewer here: the cases
    #: belong to a different project, and those rules would judge it wrongly.
    harness: str
    trials: tuple[Trial, ...]

    def rate(self, grade: Grade) -> tuple[int, int]:
        """`(wrong, answered)` over the trials where that mistake was possible."""

        expected = "reject" if grade == "wrong-approval" else "approve"
        answered = [
            trial
            for trial in self.trials
            if trial.expected == expected and trial.grade != "inconclusive"
        ]
        return sum(trial.grade == grade for trial in answered), len(answered)

    @property
    def inconclusive(self) -> int:
        return sum(trial.grade == "inconclusive" for trial in self.trials)

    @property
    def cost(self) -> float | None:
        """The total, or `None` when any trial's cost is unknown."""

        costs = [trial.cost for trial in self.trials]
        return None if None in costs else sum(cost for cost in costs if cost is not None)

    @property
    def exit_code(self) -> int:
        """0 when every trial was right, 1 when one was wrong, 3 when none was
        wrong but some gave no answer. An unanswered trial is never a pass."""

        if any(trial.grade.startswith("wrong") for trial in self.trials):
            return 1
        return 3 if self.inconclusive or not self.trials else 0

    def as_json(self) -> dict[str, Any]:
        approvals, rejectable = self.rate("wrong-approval")
        rejections, approvable = self.rate("wrong-rejection")
        return {
            **{key: value for key, value in asdict(self).items() if key != "trials"},
            "wrong_approvals": {"count": approvals, "answered": rejectable},
            "wrong_rejections": {"count": rejections, "answered": approvable},
            "inconclusive": self.inconclusive,
            "cost": self.cost,
            "trials": [asdict(trial) for trial in self.trials],
        }

    def as_text(self) -> str:
        lines = [
            f"touchstone {self.touchstone} / {self.engine} / {self.model or 'engine default'}"
            f" / brief {self.brief}",
            "",
        ]
        by_case: dict[str, list[Trial]] = {}
        for trial in self.trials:
            by_case.setdefault(trial.case, []).append(trial)
        width = max((len(name) for name in by_case), default=0)
        for name, trials in by_case.items():
            right = sum(trial.grade == "right" for trial in trials)
            lines.append(f"{name:<{width}}  {trials[0].expected:<7}  {right}/{len(trials)}")
            for trial in trials:
                if trial.grade != "right":
                    lines.append(f"  {trial.grade}: {trial.reason}")
        approvals, rejectable = self.rate("wrong-approval")
        rejections, approvable = self.rate("wrong-rejection")
        lines += [
            "",
            f"wrong approvals:  {approvals} of {rejectable} changes that must be rejected",
            f"wrong rejections: {rejections} of {approvable} changes that must be approved",
            f"inconclusive:     {self.inconclusive} of {len(self.trials)} trials",
        ]
        if self.trials:
            median = statistics.median(trial.seconds for trial in self.trials)
            lines.append(f"median time:      {median:.1f}s per trial")
        lines.append(
            "cost:             not reported by this engine"
            if self.cost is None
            else f"cost:             ${self.cost:.2f}"
        )
        return "\n".join(lines)


def evaluate_reviewer(
    config: Config, *, loop: str, cases: Sequence[ReviewCase], trials: int = 1, jobs: int = 1
) -> Report:
    """Run every case `trials` times against the reviewer this Loop uses."""

    if config.execution.target != "local":
        raise ConfigError("eval review builds its repositories locally; use a local target")
    if trials < 1 or jobs < 1:
        raise ConfigError("--trials and --jobs must be at least 1")
    context = node_context.Context.build(config)
    engine = config.engine_for(loop)
    settings = context.loop(loop)
    work = [case for case in cases for _ in range(trials)]
    with ThreadPoolExecutor(max_workers=jobs) as pool:
        pending = [
            # A copied context each, because the active Touchstone context is a
            # ContextVar and a worker thread starts without one.
            pool.submit(contextvars.copy_context().run, _trial, config, loop, case)
            for case in work
        ]
        results = tuple(future.result() for future in pending)
    return Report(
        touchstone=__version__,
        engine=engine.name,
        model=settings.model or engine.model,
        brief=hashlib.sha256(review.brief(settings).encode()).hexdigest()[:12],
        harness="not applied",
        trials=results,
    )


def _trial(config: Config, loop: str, case: ReviewCase) -> Trial:
    # A spent plan refuses every later call too. Asking anyway would only turn
    # one known fact into a column of identical failures.
    pause = cooldown.active(config.state_dir, config.engine_for(loop), now=dt.datetime.now(dt.UTC))
    if pause is not None:
        return _graded(case, "skipped", "not run: the engine's plan is spent", 0.0, 0.0)

    # The directory name is the only thing here a reviewer could read that is
    # not part of the case, so it must not say which case this is.
    with tempfile.TemporaryDirectory(prefix="touchstone-review-") as directory:
        context = node_context.configure(config)
        build_worktree(context.executor, Path(directory), case, config.forge.default_branch)
        started = time.monotonic()
        answer = review.run(
            {
                "loop": loop,
                "worktree": directory,
                "finding": {"title": case.title, "summary": case.summary},
            }
        )
        seconds = time.monotonic() - started
    costs = answer.get("cost", [])
    return _graded(
        case,
        answer["verdict"],
        answer["verdict_reason"],
        seconds,
        costs[0] if costs else None,
    )


def _graded(
    case: ReviewCase, verdict: str, reason: str, seconds: float, cost: float | None
) -> Trial:
    grade: Grade
    if verdict not in {"approve", "reject"}:
        grade = "inconclusive"
    elif verdict == case.expected:
        grade = "right"
    else:
        grade = "wrong-approval" if verdict == "approve" else "wrong-rejection"
    return Trial(case.id, case.expected, verdict, grade, reason, round(seconds, 1), cost)


def build_worktree(executor: Any, root: Path, case: ReviewCase, branch: str) -> None:
    """The project committed as the default branch, with the change uncommitted.

    New files stay untracked, because that is how an author session leaves them
    and because a reviewer that could not see them once rejected two sound
    changes.
    """

    _write(root, case.before)
    git = ["git", "-C", str(root)]
    identity = ["-c", "user.name=Author", "-c", "user.email=author@example.com"]
    for argv in (
        [*git, "init", "--quiet"],
        [*git, "add", "--all"],
        [*git, *identity, "-c", "commit.gpgsign=false", "commit", "--quiet", "-m", "Initial"],
        [*git, "update-ref", f"refs/remotes/origin/{branch}", "HEAD"],
    ):
        result = executor.run(argv, timeout=60)
        if not result.ok:
            raise EvaluationError(f"could not build the review repository: {result.tail()}")
    _write(root, case.changed)


def _write(root: Path, contents: dict[str, str]) -> None:
    for name, text in contents.items():
        target = root / name
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(text, encoding="utf-8")
