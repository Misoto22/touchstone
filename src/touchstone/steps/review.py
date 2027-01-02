"""A second session, which did not write the change, judges it."""

from touchstone import briefs
from touchstone.journal import Step
from touchstone.records import Candidate, Finding, Proof, Review
from touchstone.steps.tools import State, Tools, retry, session, spent

#: Refused above this, never cut: a verdict on part of a change reads like a
#: verdict on all of it.
LIMIT = 60_000


def review(tools: Tools, state: State) -> tuple[State, Step]:
    finding = Finding.model_validate(state["finding"])
    candidate = Candidate.model_validate(state["candidate"])
    if len(candidate.patch) > LIMIT:
        detail = f"the change is over the {LIMIT} characters that one review can carry"
        return {"review": None}, Step("review", "skipped", detail)

    task = compose(finding, candidate, Proof.model_validate(state["proof"]))
    if asked := state.get("task"):
        task += (
            "\n## Who asked for it\n\nThe owner of the repository set this task. That the"
            " change adds or alters what a user can observe is no reason to reject it, as far as"
            " the task asks for that. Judge whether it does the task, correctly and completely,"
            f" and nothing else.\n\n{briefs.quoted('task', asked['text'])}\n"
        )
    with tools.workspace.tree(candidate.base, candidate.patch) as tree:
        done = session(tools, state["run"], "reviewer", task, tree)
    if done.failure or done.report is None:
        detail = done.failure or "the session handed in nothing"
        return {"review": None}, spent("review", done, "skipped", detail)
    answer = Review.model_validate(done.report.value)
    update: State = {"review": answer.model_dump(mode="json")}
    if answer.verdict == "reject" and answer.fixable:
        update |= retry(tools, state, f"An independent reviewer rejected it: {answer.reason}")
    return update, spent("review", done, answer.verdict, answer.reason)


def compose(finding: Finding, candidate: Candidate, proof: Proof) -> str:
    """The reviewer's task. The proof is ours, so it stands outside the quoted part."""
    material = f"Intent: {finding.title}\n{finding.summary}\n\n{candidate.patch}"
    return (
        f"## The change\n\n"
        f"What a program established about its test: {proof.outcome}. {proof.detail}.\n\n"
        f"{briefs.quoted('change', material)}\n"
    )
