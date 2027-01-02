"""The jobs of one workflow run: which ran side by side, which waited, and where one stopped."""

import datetime as dt
import statistics
from collections.abc import Iterable, Mapping
from typing import Any, Literal

from touchstone.records import Record

#: `waiting`: somebody has to approve it first. `unstarted`: no machine took it.
State = Literal[
    "waiting", "queued", "running", "passed", "failed", "cancelled", "skipped", "unstarted"
]
_ENDS: dict[str, State] = {
    "success": "passed",
    "neutral": "passed",
    "skipped": "skipped",
    "failure": "failed",
    "timed_out": "failed",
    "action_required": "waiting",
    "startup_failure": "unstarted",
}
_ON_THE_WAY: dict[str, State] = {"in_progress": "running", "waiting": "waiting"}


class Stage(Record):
    """One job of the workflow's file. A matrix is one, whatever it is made of."""

    key: str
    name: str
    #: The keys of those that have to be done first.
    needs: tuple[str, ...] = ()
    #: How its jobs are called that are known before they are there.
    legs: tuple[str, ...] = ()
    #: The jobs at GitHub that belong to it.
    jobs: tuple[int, ...] = ()
    #: Where it deploys to, where the file says so.
    environment: str = ""
    #: Seconds that the longest of its jobs has usually taken lately.
    usual: float | None = None


class Job(Record):
    id: int
    name: str
    state: State
    url: str
    #: Empty until a machine has taken it.
    started: str | None = None
    finished: str | None = None
    done: int = 0
    total: int = 0
    #: The step that runs, or the one it failed at.
    step: str = ""
    #: The machine that has it.
    machine: str = ""


class Step(Record):
    number: int
    name: str
    state: State
    started: str | None = None
    finished: str | None = None


class Jobs(Record):
    """`jobs` is missing until GitHub has answered. Those that wait for others have a stage."""

    jobs: tuple[Job, ...] | None = None
    #: What the file of the workflow plans. Empty where it cannot be read.
    stages: tuple[Stage, ...] = ()
    problem: str = ""
    at: str | None = None


def read(found: Iterable[dict[str, Any]]) -> tuple[Job, ...]:
    """In the order they began, those that have not begun last."""
    jobs = [_job(each) for each in found]
    return tuple(sorted(jobs, key=lambda job: (job.started is None, job.started or "", job.id)))


def steps(told: Mapping[str, Any]) -> tuple[Step, ...]:
    """What one job does, in its order."""
    return tuple(
        Step(
            number=each["number"],
            name=each["name"],
            state=state_of(each["status"], each.get("conclusion")),
            started=each.get("started_at"),
            finished=each.get("completed_at"),
        )
        for each in told.get("steps") or ()
    )


def usual(runs: Iterable[tuple[Job, ...]]) -> dict[str, float]:
    """Seconds that each job has taken in the runs before, by its name."""
    taken: dict[str, list[float]] = {}
    for job in (job for jobs in runs for job in jobs):
        if job.state == "passed" and job.started and job.finished:
            taken.setdefault(job.name, []).append(_between(job.started, job.finished))
    return {name: statistics.median(each) for name, each in taken.items()}


def _between(one: str, other: str) -> float:
    began, ended = dt.datetime.fromisoformat(one), dt.datetime.fromisoformat(other)
    return max((ended - began).total_seconds(), 0)


def state_of(status: str, conclusion: str | None) -> State:
    """What GitHub calls it in two words."""
    if status == "completed":
        return _ENDS.get(conclusion or "", "cancelled")
    return _ON_THE_WAY.get(status, "queued")


def _job(told: dict[str, Any]) -> Job:
    steps = told.get("steps") or []
    is_over = told["status"] == "completed"
    state = state_of(told["status"], told["conclusion"])
    if state == "failed" and not steps:
        state = "unstarted"
    # GitHub gives one that never ran a time, too.
    has_run = state in ("running", "passed", "failed") or (state == "cancelled" and bool(steps))
    at = next(
        (
            step["name"]
            for step in steps
            if (step.get("conclusion") == "failure" if is_over else step["status"] == "in_progress")
        ),
        "",
    )
    return Job(
        id=told["id"],
        name=told["name"],
        state=state,
        url=told["html_url"],
        started=told["started_at"] if has_run else None,
        finished=told["completed_at"] if has_run and is_over else None,
        done=sum(step["status"] == "completed" for step in steps),
        total=len(steps),
        step=at,
        machine=told.get("runner_name") or "",
    )
