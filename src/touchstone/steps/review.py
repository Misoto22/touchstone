"""A second session, which did not write the change, judges it."""

from __future__ import annotations

from pydantic import ValidationError

from touchstone import briefs
from touchstone.journal import Step
from touchstone.records import Candidate, Finding, Proof, Review
from touchstone.steps.tools import State, Tools

#: Refused above this, never cut: a verdict on part of a change reads like a
#: verdict on all of it.
LIMIT = 60_000


def review(tools: Tools, state: State) -> tuple[State, Step]:
    finding = Finding.model_validate(state["finding"])
    candidate = Candidate.model_validate(state["candidate"])
    if len(candidate.patch) > LIMIT:
        detail = f"the change is over the {LIMIT} characters that one review can carry"
        return {"review": None}, Step("review", "skipped", detail)

    prompt = compose(finding, candidate, Proof.model_validate(state["proof"]))
    with tools.workspace.tree(candidate.base, candidate.patch) as tree:
        session = tools.reviewer.review(prompt, tree=tree, schema=Review.model_json_schema())
    used = {
        "cost": session.cost,
        "tokens_in": session.tokens_in,
        "tokens_out": session.tokens_out,
        "brief": briefs.digest("review"),
    }
    if not session.ok:
        return {"review": None}, Step("review", "skipped", session.failure, **used)
    try:
        answer = Review.model_validate_json(session.text)
    except ValidationError:
        detail = "the reviewer's answer could not be read"
        return {"review": None}, Step("review", "skipped", detail, **used)
    return (
        {"review": answer.model_dump(mode="json")},
        Step("review", answer.verdict, answer.reason, **used),
    )


def compose(finding: Finding, candidate: Candidate, proof: Proof) -> str:
    """The reviewer's prompt. The proof is ours, so it stands outside the quoted part."""
    material = f"Intent: {finding.title}\n{finding.summary}\n\n{candidate.patch}"
    return (
        f"{briefs.text('review')}\n## The change\n\n"
        f"What a program established about its test: {proof.outcome}. {proof.detail}.\n\n"
        f"{briefs.quoted('change', material)}\n"
    )
