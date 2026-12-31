"""The project's whole test suite and checks, on the change exactly as proposed."""

from __future__ import annotations

from touchstone.journal import Step
from touchstone.records import Candidate, Checks, Finding
from touchstone.steps.tools import State, Tools, ending, prepare, project


def verify(tools: Tools, state: State) -> tuple[State, Step]:
    candidate = Candidate.model_validate(state["candidate"])
    checks = _check(tools, candidate)
    step = Step("verify", "passed" if checks.passed else "failed", checks.detail)
    if checks.passed:
        return {}, step
    finding = Finding.model_validate(state["finding"])
    tools.journal.settle(state["run"], finding, candidate.paths, "failed", checks.detail)
    return {"outcome": "failed", "detail": checks.detail}, step


def _check(tools: Tools, candidate: Candidate) -> Checks:
    settings = tools.config.project
    with tools.workspace.tree(candidate.base, candidate.patch) as tree:
        problem = prepare(tools, tree)
        if problem:
            return Checks(passed=False, detail=problem)
        for command in (settings.test, *settings.checks):
            result = project(tools, tree, command)
            if not result.ok:
                return Checks(passed=False, detail=f"`{' '.join(command)}` {ending(result)}")
    return Checks(passed=True, detail=f"{1 + len(settings.checks)} commands passed")
