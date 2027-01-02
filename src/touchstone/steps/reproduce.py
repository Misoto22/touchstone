"""Run the finding's own test on the old code and the new. No model takes part."""

from pathlib import Path

from touchstone.command import Result
from touchstone.journal import Step
from touchstone.records import Candidate, Finding, Proof
from touchstone.steps.tools import State, Tools, ending, give_up, prepare, project, retry
from touchstone.workspace import under


def reproduce(tools: Tools, state: State) -> tuple[State, Step]:
    finding = Finding.model_validate(state["finding"])
    candidate = Candidate.model_validate(state["candidate"])
    proof = _prove(tools, finding, candidate)
    update: State = {"proof": proof.model_dump(mode="json")}
    if proof.outcome == "refuted":
        again = retry(tools, state, f"Its test does not prove the fix: {proof.detail}.")
        update |= again or give_up(tools, state, "refuted", proof.detail)
    return update, Step("reproduce", proof.outcome, proof.detail)


def _prove(tools: Tools, finding: Finding, candidate: Candidate) -> Proof:
    settings = tools.config.project
    if tools.config.sandbox.kind == "github":
        return Proof(outcome="unproven", detail="only the checks on GitHub can run its tests")
    if not finding.tests:
        return Proof(outcome="unproven", detail="the author named no test")
    for name in finding.tests:
        if name not in candidate.paths or not under(name, settings.test_paths):
            return Proof(
                outcome="unproven", detail=f"{name} is not a test that the change adds or edits"
            )

    with tools.workspace.tree(candidate.base) as tree:
        problem = prepare(tools, tree, candidate.base)
        if problem:
            return Proof(outcome="unproven", detail=f"setup failed on the old code: {problem}")
        # A test file that already fails would "prove" any finding.
        existing = tuple(name for name in finding.tests if (tree / name).exists())
        if existing:
            result = _test(tools, tree, existing)
            if not result.ok:
                detail = f"the test files did not pass before the change: {ending(result)}"
                return Proof(outcome="unproven", detail=detail)

    # Everything under the test paths comes along, since a test may need a new
    # fixture. None of the fix does.
    with tools.workspace.tree(candidate.base, candidate.patch, only=settings.test_paths) as tree:
        problem = prepare(tools, tree, candidate.base)
        if problem:
            return Proof(outcome="unproven", detail=f"setup failed without the fix: {problem}")
        before = _test(tools, tree, finding.tests)
    if before.ok:
        return Proof(outcome="refuted", detail="the test passes without the fix")
    if before.timed_out or before.code not in settings.test_failed:
        detail = f"the test could not run without the fix: it {ending(before)}"
        return Proof(outcome="unproven", detail=detail)

    with tools.workspace.tree(candidate.base, candidate.patch) as tree:
        problem = prepare(tools, tree, candidate.base)
        if problem:
            return Proof(outcome="refuted", detail=f"setup fails with the fix: {problem}")
        after = _test(tools, tree, finding.tests)
    if not after.ok:
        return Proof(outcome="refuted", detail=f"the test fails with the fix: it {ending(after)}")
    return Proof(outcome="proven", detail="the test fails without the fix and passes with it")


def _test(tools: Tools, tree: Path, names: tuple[str, ...]) -> Result:
    return project(tools, tree, (*tools.config.project.test, *names))
