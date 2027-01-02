"""A model that only reads names the places worth a closer look, unless GitHub names them."""

from pydantic import TypeAdapter

from touchstone import subjects
from touchstone.history import repeated
from touchstone.journal import Step
from touchstone.records import Suspect
from touchstone.steps.diagnose import diagnose
from touchstone.steps.searching import places, searched
from touchstone.steps.soundness import unsound
from touchstone.steps.tools import State, Tools, focus, session, spent

_Suspects = TypeAdapter(tuple[Suspect, ...])


def scout(tools: Tools, state: State) -> tuple[State, Step]:
    loop = tools.config.loop[state["loop"]]
    if loop.source == "checks":
        return diagnose(tools, state)
    files = tools.workspace.files(state["base"])
    subject = subjects.following(tools.config, tools.journal, state["loop"], files)
    if not subject:
        detail = "every subject of this agent is switched off"
        return {"outcome": "clean", "detail": detail}, Step("scout", "clean", detail)
    state = {**state, "subject": subject}
    if problem := unsound(tools, state["base"]):
        detail = f"the project's own tests fail already: {problem.splitlines()[0]}"
        return {"outcome": "broken", "detail": detail}, Step("scout", "broken", detail)
    if tools.config.model.scout is None:
        _begin(tools, state)
        return {"suspects": None, "subject": subject}, Step(
            "scout", "skipped", "the author searches"
        )
    _begin(tools, state)
    with tools.workspace.tree(state["base"]) as tree:
        task = f"## What to look for\n\n{focus(tools, state)}\n\n{places(tools, state)}"
        done = session(tools, state["run"], "scout", task, tree)
    if done.failure or done.report is None:
        detail = done.failure or "the session handed in nothing"
        return {"outcome": "stopped", "detail": detail}, spent("scout", done, "stopped", detail)
    suspects = _Suspects.validate_python(done.report.value["suspects"])
    searched(tools, state, done, without=[path for each in suspects for path in each.paths])
    known = tools.journal.known()
    fresh = [
        suspect
        for suspect in suspects
        if not repeated(suspect.title, suspect.paths, known, tools.memory, tools.config.project)
    ]
    detail = f"{len(suspects)} suspects, {len(fresh)} of them new"
    if not fresh:
        return {"outcome": "clean", "detail": detail}, spent("scout", done, "clean", detail)
    return (
        {
            "suspects": [suspect.model_dump(mode="json") for suspect in fresh],
            "subject": subject,
        },
        spent("scout", done, "ok", detail),
    )


def _begin(tools: Tools, state: State) -> None:
    """The next run of this loop is about another subject."""
    if not state.get("rehearsal"):
        tools.journal.begin_subject(state["loop"], state["subject"])
