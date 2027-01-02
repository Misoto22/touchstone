"""The order of the steps. The only place that knows it.

    observe -> scout -> repair -> reproduce -> verify -> review -> publish -> await -> decide
                        ^  |          |           |         |
                        |  +-- next   +-----------+---------+
                        |      suspect   evidence of what is wrong
                        +---------------------------------------

A run that follows up on an open pull request enters at `revisit` instead of
`observe`, and ends with `update` and `respond` instead of `publish`.

LangGraph stores the state after every step. A run that was cut short goes on
where it was, and one that waits for a person can wait for weeks.
"""

import time
from collections.abc import Callable
from typing import Any

from langgraph.checkpoint.base import BaseCheckpointSaver
from langgraph.graph import END, START, StateGraph
from langgraph.types import interrupt

from touchstone import trace
from touchstone.journal import Step
from touchstone.steps.follow_up import respond, revisit, update
from touchstone.steps.observe import observe
from touchstone.steps.publish import decide, publish
from touchstone.steps.repair import repair
from touchstone.steps.reproduce import reproduce
from touchstone.steps.review import review
from touchstone.steps.scout import scout
from touchstone.steps.tools import Paused, State, Tools, spent
from touchstone.steps.verify import verify

Work = Callable[[Tools, State], tuple[State, Step]]
WAITING = "await_person"
#: The steps of a run in which everything goes well, for showing how far one is.
NEW = ("observe", "scout", "repair", "reproduce", "verify", "review", "publish")
#: With a task there is nothing to search for.
TASK = tuple(name for name in NEW if name != "scout")
FOLLOW_UP = ("revisit", "repair", "reproduce", "verify", "review", "update", "respond")


def build(tools: Tools, checkpoints: BaseCheckpointSaver | None = None) -> Any:
    graph = StateGraph(State)
    steps: dict[str, Work] = {
        "observe": observe,
        "scout": scout,
        "repair": repair,
        "reproduce": reproduce,
        "verify": verify,
        "review": review,
        "publish": publish,
        "decide": decide,
        "revisit": revisit,
        "update": update,
        "respond": respond,
    }
    for name, work in steps.items():
        graph.add_node(name, recorded(tools, name, work))
    graph.add_node(WAITING, _await_person)

    over = ["respond", END]
    entrances = ["observe", "publish", "revisit", "update", "respond"]
    graph.add_conditional_edges(START, _entrance, entrances)
    graph.add_conditional_edges("revisit", _unless_over("repair"), ["repair", *over])
    graph.add_conditional_edges("observe", _after_observe, ["scout", "repair", END])
    graph.add_conditional_edges("scout", _unless_over("repair"), ["repair", END])
    graph.add_conditional_edges("repair", _after_repair, ["repair", "reproduce", *over])
    graph.add_conditional_edges("reproduce", _or_mend("verify"), ["repair", "verify", *over])
    graph.add_conditional_edges("verify", _or_mend("review"), ["repair", "review", *over])
    graph.add_conditional_edges("review", _after_review, ["repair", "publish", "update", *over])
    graph.add_conditional_edges("publish", _unless_waiting, [WAITING, END])
    graph.add_edge("update", "respond")
    graph.add_conditional_edges("respond", _unless_waiting, [WAITING, END])
    graph.add_edge(WAITING, "decide")
    graph.add_edge("decide", END)
    return graph.compile(checkpointer=checkpoints)


def recorded(tools: Tools, name: str, work: Work) -> Callable[[State], State]:
    """A step that writes down what it did and what it took."""

    def node(state: State) -> State:
        started = time.monotonic()
        tools.journal.begin(state["run"], name)
        with trace.span(name, run=state["run"], loop=state["loop"]) as current:
            pause = None
            try:
                update, step = work(tools, state)
            except Paused as caught:
                pause = caught
                step = spent(name, pause.session, "paused", str(pause))
            trace.describe(current, step)
        tools.journal.step(state["run"], step, time.monotonic() - started)
        if pause is not None:
            raise pause
        return update

    return node


def _entrance(state: State) -> str:
    """A change that a run elsewhere prepared only has to be published."""
    if state.get("pull"):
        if state.get("outcome"):
            return "respond"
        return "update" if state.get("proof") else "revisit"
    return "publish" if state.get("candidate") else "observe"


def _await_person(state: State) -> State:
    # Apart from `decide`, so that a decision GitHub did not take is kept and
    # can be carried out later.
    return {"decision": interrupt(state["detail"])}


def _unless_over(following: str) -> Callable[[State], str]:
    return lambda state: _over(state) if state.get("outcome") else following


def _after_observe(state: State) -> str:
    return _unless_over("repair" if state.get("task") else "scout")(state)


def _over(state: State) -> str:
    """Somebody waits for an answer on a pull request, also when nothing came of it."""
    return "respond" if state.get("pull") else END


def _or_mend(following: str) -> Callable[[State], str]:
    def route(state: State) -> str:
        if state.get("outcome"):
            return _over(state)
        return "repair" if state.get("feedback") else following

    return route


def _after_review(state: State) -> str:
    return _or_mend("update" if state.get("pull") else "publish")(state)


def _after_repair(state: State) -> str:
    if state.get("outcome"):
        return _over(state)
    return "reproduce" if state.get("candidate") else "repair"


def _unless_waiting(state: State) -> str:
    return WAITING if state["outcome"] == "waiting" else END
