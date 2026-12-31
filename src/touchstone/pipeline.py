"""The order of the steps. The only place that knows it."""

from __future__ import annotations

import time
from collections.abc import Callable
from functools import partial
from typing import Any

from langgraph.graph import END, START, StateGraph

from touchstone.journal import Step
from touchstone.steps.observe import observe
from touchstone.steps.propose import propose
from touchstone.steps.publish import ask, publish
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
    "ask": ask,
}


def build(tools: Tools) -> StateGraph:
    """The graph. Any step may end the run by setting an outcome."""
    graph = StateGraph(State)
    names = list(STEPS)
    for name in names:
        # Keys and node names share a namespace in LangGraph, and `review` is both.
        graph.add_node(f"step_{name}", partial(_recorded, STEPS[name], tools))
    graph.add_edge(START, f"step_{names[0]}")
    for name, following in zip(names, names[1:], strict=False):
        graph.add_conditional_edges(
            f"step_{name}", partial(_next, f"step_{following}"), [f"step_{following}", END]
        )
    graph.add_edge(f"step_{names[-1]}", END)
    return graph


def _next(following: str, state: State) -> str:
    return END if state.get("outcome") else following


def _recorded(
    step: Callable[[Tools, State], tuple[State, Step]], tools: Tools, state: State
) -> dict[str, Any]:
    """Run one step and write down what it did and what it took."""
    started = time.monotonic()
    update, record = step(tools, state)
    tools.journal.step(state["run"], record, time.monotonic() - started)
    return dict(update)
