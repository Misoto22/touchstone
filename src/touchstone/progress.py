"""How far each run is, as plain records for whoever watches from outside."""

import sqlite3
from collections import Counter
from typing import Literal

from touchstone.config import REQUEST
from touchstone.graph import FOLLOW_UP, NEW, TASK
from touchstone.journal import FINE, Journal
from touchstone.records import Record


class Stage(Record):
    """One step of a run, whether it was reached or not."""

    name: str
    state: Literal["done", "running", "ahead", "failed", "skipped"]
    #: Seconds such a step has usually taken lately.
    usual: float | None = None
    started: str | None = None
    #: How often it was begun in this run: more than once when something later sent the change back.
    rounds: int = 0
    seconds: float | None = None
    result: str = ""
    detail: str = ""
    model: str | None = None
    tokens: int | None = None


class Progress(Record):
    """One run. `outcome` is missing while it goes on."""

    id: str
    loop: str
    #: What was asked for, or what it found. Empty while that is open, or when nothing was.
    title: str
    started: str
    finished: str | None
    #: As in CONTEXT.md, or `interrupted`: its process ended without a word.
    outcome: str | None
    detail: str
    fine: bool
    follows: int | None
    pull: int | None
    #: Author sessions so far. Above one, a check or the reviewer sent the change back.
    attempts: int
    stages: tuple[Stage, ...]
    #: The tool the model took up last, while a run goes on.
    tool: str = ""
    target: str = ""
    calls: int = 0


def latest(journal: Journal, limit: int) -> tuple[Progress, ...]:
    """The latest runs, the newest first."""
    live = journal.live()
    usual: dict[str, dict[str, float]] = {}
    found = []
    runs = journal.runs(limit)
    steps = journal.steps(*(run["id"] for run in runs))
    for run in runs:
        if run["loop"] not in usual:
            usual[run["loop"]] = journal.usual(run["loop"])
        found.append(_progress(run, steps[run["id"]], live.get(run["id"]), usual[run["loop"]]))
    return tuple(found)


def _progress(
    run: sqlite3.Row, steps: list[sqlite3.Row], live: sqlite3.Row | None, usual: dict[str, float]
) -> Progress:
    # A run that is being continued still carries how it stopped before.
    plan = FOLLOW_UP if run["follows"] else TASK if run["loop"] == REQUEST else NEW
    outcome = None if live else run["outcome"] or "interrupted"
    return Progress(
        id=run["id"],
        loop=run["loop"],
        title=run["title"],
        started=run["started"],
        finished=None if live else run["finished"],
        outcome=outcome,
        detail="" if live else run["detail"] or "",
        fine=live is not None or outcome in FINE,
        follows=run["follows"],
        pull=run["pull"],
        attempts=sum(step["name"] == "repair" for step in steps)
        + bool(live and live["step"] == "repair"),
        stages=_stages(plan, steps, live, outcome, usual),
        tool=live["tool"] if live else "",
        target=live["target"] if live else "",
        calls=live["calls"] if live else 0,
    )


def _stages(
    plan: tuple[str, ...],
    steps: list[sqlite3.Row],
    live: sqlite3.Row | None,
    outcome: str | None,
    usual: dict[str, float],
) -> tuple[Stage, ...]:
    reached: dict[str, Stage] = {}
    rounds: Counter[str] = Counter()

    def reach(stage: Stage) -> None:
        rounds[stage.name] += 1
        # Whoever goes back to an earlier step has the later ones ahead again.
        for name in plan[plan.index(stage.name) :]:
            reached.pop(name, None)
        reached[stage.name] = stage

    for step in steps:
        if step["name"] not in plan:
            continue
        counted = [step[name] for name in ("tokens_in", "tokens_out") if step[name] is not None]
        reach(
            Stage(
                name=step["name"],
                state="done",
                usual=usual.get(step["name"]),
                started=step["started"],
                seconds=step["seconds"],
                result=step["result"],
                detail=step["detail"],
                model=step["model"],
                tokens=sum(counted) if counted else None,
            )
        )
    last = next(reversed(reached), None)
    if live and live["step"] in plan:
        name = live["step"]
        # The step that has just ended stays in the row until the next begins.
        if name not in reached or reached[name].started < live["started"]:
            reach(Stage(name=name, state="running", usual=usual.get(name), started=live["started"]))
    elif not live and last and outcome not in FINE:
        reached[last] = reached[last].model_copy(update={"state": "failed"})
    rest = "ahead" if live else "skipped"
    return tuple(
        (reached.get(name) or Stage(name=name, state=rest, usual=usual.get(name))).model_copy(
            update={"rounds": rounds[name]}
        )
        for name in plan
    )
