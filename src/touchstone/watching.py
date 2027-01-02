"""Working through projects without end: their loops in turn, and what is open in between."""

import sys
import time
from collections.abc import Callable, Sequence
from dataclasses import dataclass

from touchstone import choices, runner
from touchstone.config import UPGRADE
from touchstone.forge import ForgeError
from touchstone.journal import Journal
from touchstone.steps.tools import State, Tools

#: Runs in a row that may go wrong before a project is left alone.
_PATIENCE = 3
#: Seconds between two looks at the open pull requests.
_LOOK = 600
#: And between two looks for a task, which only asks the journal.
_GLANCE = 5
#: Seconds the sandbox may take to come up. After a restart it begins when we do.
_COMING_UP = 300


@dataclass(slots=True)
class _Watched:
    tools: Tools
    loops: Sequence[str]
    turn: int = 0
    wrong: int = 0

    @property
    def name(self) -> str:
        return self.tools.config.project.repository

    @property
    def provider(self) -> str:
        """Who writes the changes now. The app may have chosen another since the start."""
        return choices.applied(self.tools.config).model.author.provider


def watch(
    projects: Sequence[Tools],
    every: float,
    report: Callable[[State], bool],
    loops: Sequence[str] = (),
) -> None:
    """Run one thing at a time, and begin something new once in `every` seconds.

    `report` tells about a run and says whether it went well. A project whose runs
    keep failing is left alone. It ends when that is so for all of them.
    """
    _await_sandboxes(projects)
    working = [_Watched(each, loops or _in_turn(each)) for each in projects]
    due = time.monotonic()
    while working:
        paused = [each for each in working if each.tools.journal.paused()]
        # Those of one provider use one allowance: what stopped one would stop the others.
        spent = {each.provider for each in paused}
        for each in [each for each in working if each.provider not in spent]:
            _attempt(working, each, _pending, report)
        if working and time.monotonic() >= due:
            due = time.monotonic() + every
            if paused:
                working.remove(paused[0])
                working.append(paused[0])
                _attempt(working, paused[0], _resume, report)
            able = next((each for each in working if each.provider not in spent), None)
            if able:
                # The others get their turn before it gets another.
                working.remove(able)
                working.append(able)
                _attempt(working, able, _begin, report)
        if working:
            _rest(working, min(_LOOK, every))


def _await_sandboxes(projects: Sequence[Tools]) -> None:
    """What is still missing in the end is for the runs to say."""
    until = time.monotonic() + _COMING_UP
    while any(each.sandbox.check() for each in projects) and time.monotonic() < until:
        time.sleep(_GLANCE)


def _in_turn(tools: Tools) -> list[str]:
    """What is broken comes first: nothing else can be proven until it is mended."""
    loops = tools.config.loop
    return sorted(loops, key=lambda name: (loops[name].source != "checks", name))


def _attempt(
    working: list[_Watched],
    each: _Watched,
    step: Callable[[_Watched], State | None],
    report: Callable[[State], bool],
) -> None:
    try:
        state = step(each)
    except (runner.Busy, ForgeError) as error:
        print(f"touchstone: {each.name}: {error}", file=sys.stderr, flush=True)
        return
    if state is None:
        return
    each.wrong = 0 if report(state) else each.wrong + 1
    if each.wrong == _PATIENCE:
        working.remove(each)
        print(
            f"touchstone: {each.wrong} runs in a row went wrong in {each.name}; leaving it alone",
            file=sys.stderr,
            flush=True,
        )


def _pending(each: _Watched) -> State | None:
    """What was begun or asked for already. Looking costs no model."""
    # A run that was killed goes on first, then what a person asked for.
    tools = each.tools
    state = runner.recover(tools) or runner.take(tools) or runner.settle(tools)
    if state is None:
        for done, step in (
            ("merged", runner.merge),
            ("closed", runner.drop),
            ("upgraded", runner.upgrade),
        ):
            try:
                if found := step(tools):
                    print(f"{done} {found}", flush=True)
            except ForgeError as error:
                # GitHub refused this one, which is no reason to leave the others.
                print(f"touchstone: {each.name}: {error}", file=sys.stderr, flush=True)
        state = runner.follow_up(tools)
    return state


def _begin(each: _Watched) -> State:
    loop = each.loops[each.turn % len(each.loops)]
    each.turn += 1
    return runner.start(each.tools, loop)


def _resume(each: _Watched) -> State:
    return runner.resume(each.tools, each.tools.journal.paused())


def _asked(journal: Journal) -> bool:
    """Whether somebody waits for a run. What is to be upgraded waits for its checks instead."""
    return any(task.loop != UPGRADE for task in journal.queued())


def _rest(working: Sequence[_Watched], seconds: float) -> None:
    """Wait, unless somebody sets a task that could begin."""
    until = time.monotonic() + seconds
    while (left := until - time.monotonic()) > 0:
        journals = [each.tools.journal for each in working]
        if any(_asked(each) for each in journals) and not any(each.paused() for each in journals):
            return
        time.sleep(min(_GLANCE, left))
