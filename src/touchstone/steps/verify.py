"""The project's whole test suite and checks, on the change exactly as proposed."""

from touchstone.command import Result
from touchstone.journal import Step
from touchstone.records import Candidate
from touchstone.steps.tools import State, Tools, ending, give_up, prepare, project, retry

#: How much of a failing command its author is shown.
_OUTPUT = 3_000


def verify(tools: Tools, state: State) -> tuple[State, Step]:
    candidate = Candidate.model_validate(state["candidate"])
    settings = tools.config.project
    if tools.config.sandbox.kind == "github":
        return {}, Step("verify", "skipped", "the checks on GitHub test it once it is open")
    with tools.workspace.tree(candidate.base, candidate.patch) as tree:
        problem = prepare(tools, tree, candidate.base)
        if problem:
            return _failed(tools, state, problem, "")
        for command in (settings.test, *settings.checks):
            result = project(tools, tree, command)
            if not result.ok:
                detail = f"`{' '.join(command)}` {ending(result)}"
                return _failed(tools, state, detail, _shown(result))
    return {}, Step("verify", "passed", f"{1 + len(settings.checks)} commands passed")


def _failed(tools: Tools, state: State, detail: str, output: str) -> tuple[State, Step]:
    step = Step("verify", "failed", detail)
    again = retry(tools, state, f"The project's checks fail with it: {detail}\n{output}")
    return again or give_up(tools, state, "failed", detail), step


def _shown(result: Result) -> str:
    return (result.stdout + result.stderr).strip()[-_OUTPUT:]
