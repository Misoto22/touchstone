"""A model looks for one defect and leaves a fix behind."""

from __future__ import annotations

from pathlib import Path
from typing import Annotated

from pydantic import Field, TypeAdapter, ValidationError

from touchstone import briefs
from touchstone.journal import OPEN, Known, Step
from touchstone.records import Finding, Nothing
from touchstone.steps.tools import State, Tools, prepare

ANSWER = ".touchstone-finding.json"
_Answer: TypeAdapter[Nothing | Finding] = TypeAdapter(
    Annotated[Nothing | Finding, Field(discriminator="status")]
)


def propose(tools: Tools, state: State) -> tuple[State, Step]:
    project = tools.config.project
    prompt = briefs.fill(
        "propose",
        focus=tools.config.loop[state["loop"]].focus,
        test_paths=", ".join(project.test_paths),
        test_command=" ".join(project.test),
        answer_file=ANSWER,
        known=_known(tools.journal.known()),
    )
    with tools.workspace.tree(state["base"]) as tree:
        problem = prepare(tools, tree)
        if problem:
            return _end("blocked", problem), Step("propose", "blocked", problem)
        session = tools.author.author(prompt, tree=tree, commands=(project.test,))
        used = {
            "cost": session.cost,
            "tokens_in": session.tokens_in,
            "tokens_out": session.tokens_out,
            "brief": briefs.digest("propose"),
        }
        if not session.ok:
            return _end("stopped", session.failure), Step(
                "propose", "stopped", session.failure, **used
            )
        answer = _take(tree / ANSWER)
        if isinstance(answer, str):
            return _end("inconclusive", answer), Step("propose", "inconclusive", answer, **used)
        if isinstance(answer, Nothing):
            return _end("clean", answer.summary), Step("propose", "clean", answer.summary, **used)
        candidate = tools.workspace.capture(tree, state["base"])
    if candidate is None:
        detail = "a defect was reported but no file changed"
        return _end("inconclusive", detail), Step("propose", "inconclusive", detail, **used)
    return (
        {"finding": answer.model_dump(mode="json"), "candidate": candidate.model_dump(mode="json")},
        Step("propose", "proposed", answer.title, **used),
    )


def _end(outcome: str, detail: str) -> State:
    return {"outcome": outcome, "detail": detail}


def _take(path: Path) -> Nothing | Finding | str:
    """The author's answer, or why there is none. The file does not belong to the fix."""
    try:
        raw = path.read_text(encoding="utf-8")
    except (OSError, UnicodeDecodeError):
        return "the session left no readable answer"
    path.unlink()
    try:
        return _Answer.validate_json(raw)
    except ValidationError as error:
        first = error.errors(include_input=False, include_url=False)[0]
        where = ".".join(str(part) for part in first["loc"])
        return f"the session's answer is not valid: {where or 'the file'}: {first['msg']}"


def _known(findings: tuple[Known, ...]) -> str:
    """Earlier findings with their fate. A title alone would not say why to stay away."""
    if not findings:
        return ""
    lines = ["", "## Already reported: do not raise these again", ""]
    lines += [f"- {known.title} ({known.state}: {known.reason})" for known in findings]
    held = sorted({path for known in findings if known.state in OPEN for path in known.paths})
    if held:
        lines += ["", "Open pull requests change these files. Prefer a defect elsewhere:", ""]
        lines += [f"- {path}" for path in held]
    return "\n".join(lines)
