"""The order of the steps. The only place that knows it."""

from __future__ import annotations

import time
from collections.abc import Callable
from itertools import pairwise

from touchstone.journal import Step
from touchstone.steps.observe import observe
from touchstone.steps.propose import propose
from touchstone.steps.publish import publish
from touchstone.steps.reproduce import reproduce
from touchstone.steps.review import review
from touchstone.steps.tools import State, Tools
from touchstone.steps.verify import verify

STEPS: dict[str, Callable[[Tools, State], tuple[State, Step]]] = {
    "observe": observe,
    "propose": propose,
    "reproduce": reproduce,
    "verify": verify,
    "review": review,
    "publish": publish,
}
FIRST = next(iter(STEPS))
_FOLLOWING = dict(pairwise(STEPS))


def advance(tools: Tools, state: State, name: str) -> State:
    """Run the steps from `name` until one of them sets an outcome.

    The state is stored after every step, together with the step that comes
    next, so a run cut short continues where it was instead of paying for the
    same model session twice.
    """
    while True:
        state = perform(tools, state, STEPS[name])
        if "outcome" in state:
            return state
        name = _FOLLOWING[name]
        tools.journal.save(state["run"], state, name)


def perform(
    tools: Tools, state: State, step: Callable[[Tools, State], tuple[State, Step]]
) -> State:
    """Run one step and write down what it did and what it took."""
    started = time.monotonic()
    update, record = step(tools, state)
    tools.journal.step(state["run"], record, time.monotonic() - started)
    return State(**{**state, **update})
