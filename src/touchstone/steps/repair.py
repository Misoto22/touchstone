"""A model examines one suspicion, and leaves a fix and a test behind."""

from touchstone import briefs
from touchstone.history import held, repeated
from touchstone.journal import OPEN, Step
from touchstone.records import Candidate, Finding, Suspect
from touchstone.steps.diagnose import dealt_with
from touchstone.steps.searching import examined, places, searched
from touchstone.steps.tools import State, Tools, focus, forbidden, prepare, session, spent, warm_up

#: Earlier findings named in the task. Older ones are found with `recall`.
_RECENT = 15


def repair(tools: Tools, state: State) -> tuple[State, Step]:
    """One attempt. A later attempt starts from the change the last one made."""
    earlier = Candidate.model_validate(state["candidate"]) if state.get("feedback") else None
    attempt = state["attempt"] + 1
    warm_up(tools, state["base"])
    with tools.workspace.tree(state["base"], earlier.patch if earlier else "") as tree:
        problem = prepare(tools, tree, state["base"])
        task = _task(tools, state)
        if problem and tools.config.find(state["loop"]).source == "checks":
            # It may be the very thing that fails on GitHub.
            task += f"\nPreparing the project for its tests fails here too: {problem}.\n"
        elif problem:
            return _end("blocked", problem), Step("repair", "blocked", problem)
        role: briefs.Brief = "task" if state.get("task") else "author"
        done = session(tools, state["run"], "author", task, tree, role)
        if done.failure or done.report is None:
            detail = done.failure or "the session handed in nothing"
            return _end("stopped", detail), spent("repair", done, "stopped", detail)
        dealt_with(tools, state)
        if done.report.tool == "report_nothing":
            detail = done.report.value["summary"]
            if state.get("pull") or state.get("task"):
                return _end("kept", detail), spent("repair", done, "kept", detail)
            if state.get("suspects") and not state.get("feedback"):
                # Read and judged: what the scout suspected there is settled.
                examined(tools, state, state["suspects"][0]["paths"])
            elif not state.get("feedback"):
                searched(tools, state, done)
            return _dismiss(state, detail), spent("repair", done, "nothing", detail)
        finding = Finding.model_validate(done.report.value)
        if state.get("pull"):
            # The title names the finding, and with it the branch.
            title = Finding.model_validate(state["finding"]).title
            finding = finding.model_copy(update={"title": title})
        candidate = tools.workspace.capture(tree, state["base"])
    if candidate is None:
        detail = "a defect was reported but no file changed"
        return _end("inconclusive", detail), spent("repair", done, "inconclusive", detail)
    if state.get("suspects") is None and not (state.get("feedback") or state.get("task")):
        searched(tools, state, done, without=candidate.paths)
    broken = forbidden(tools, candidate)
    if broken:
        return _end("forbidden", broken), spent("repair", done, "forbidden", broken)
    if state.get("pull"):
        before = tools.workspace.published(*(state["pull"][k] for k in ("branch", "head", "base")))
        if before == candidate:
            detail = finding.answer or "the change is right as it is"
            return _end("kept", detail), spent("repair", done, "kept", detail)
        return _proposed(finding, candidate, attempt), spent(
            "repair", done, "proposed", finding.title
        )
    # A task is new by being set, and its owner knows what is open.
    repeat = not state.get("task") and repeated(
        finding.title,
        candidate.paths,
        tools.journal.known(),
        tools.memory,
        tools.config.project,
    )
    if repeat:
        return _end("duplicate", repeat), spent("repair", done, "duplicate", repeat)
    return _proposed(finding, candidate, attempt), spent("repair", done, "proposed", finding.title)


def _proposed(finding: Finding, candidate: Candidate, attempt: int) -> State:
    return {
        "finding": finding.model_dump(mode="json"),
        "candidate": candidate.model_dump(mode="json"),
        "proof": None,
        "review": None,
        "attempt": attempt,
        "feedback": "",
    }


def _task(tools: Tools, state: State) -> str:
    project = tools.config.project
    parts = [
        f"## What this is about\n\n{focus(tools, state)}",
        _tests(tools),
    ]
    suspects = state.get("suspects")
    pull = state.get("pull")
    asked = state.get("task")
    if pull:
        finding = Finding.model_validate(state["finding"])
        parts = [
            parts[1],
            "## Follow up on your pull request\n\nThe repository holds your fix for this defect as"
            f" it is under review: {finding.title}\n\n{finding.summary}\n\n{pull['request']}\n\n"
            "Keep the change to this one defect. Hand in `report_fix` for the whole change as it"
            " is then, with what you did about each point in `answer`. If nothing should change,"
            " use `report_nothing` and say why; people read that as your reply.",
        ]
        if state["attempt"]:
            parts.append(
                "## Your last attempt did not hold up\n\n"
                + briefs.quoted("evidence", state["feedback"])
            )
    elif asked:
        parts = [f"## The task\n\n{asked['text']}", parts[1]]
        if state.get("feedback"):
            parts.append(
                "## Mend your change\n\nThe repository holds your earlier work on this task. It did"
                " not hold up. Correct it and report it again.\n\n"
                + briefs.quoted("evidence", state["feedback"])
            )
    elif state.get("feedback"):
        finding = Finding.model_validate(state["finding"])
        parts.append(
            "## Mend your change\n\nThe repository holds your earlier fix for this defect:"
            f" {finding.title}\n\nIt did not hold up. Correct it and report it again, or report"
            " nothing if the defect is not real after all.\n\n"
            + briefs.quoted("evidence", state["feedback"])
        )
    elif suspects:
        suspect = Suspect.model_validate(suspects[0])
        if tools.config.find(state["loop"]).source == "checks":
            parts.append(
                "## Mend what fails\n\nThese checks fail on GitHub on the default branch. Find the"
                " cause and mend it, in the code or in the workflow. Never make a check pass by"
                " weakening or skipping it. A test that fails already is proof enough; then leave"
                " `tests` empty and name it in `rationale`. If the cause is outside the repository,"
                " such as a credential, a quota or a service that was away, report nothing and say"
                " what it is.\n\n" + briefs.quoted("checks", suspect.reason)
            )
        else:
            parts.append(_suspicion(suspect))
    else:
        parts.append(
            "## Find the defect yourself\n\nSearch for it, then fix the one you can prove."
        )
        parts.append(places(tools, state))
    known = tools.journal.known()[:_RECENT]
    if known and not (pull or asked or state.get("feedback")):
        lines = [f"- {k.title} ({k.state}: {k.reason}) in {', '.join(k.paths)}" for k in known]
        parts.append(
            "## Raised before: do not raise these again\n\n"
            + briefs.quoted("history", "\n".join(lines))
        )
        taken = {path for k in known if k.state in OPEN for path in held(k.paths, project)}
        if taken:
            parts.append(
                "Open pull requests hold these files, and another change to them is thrown away."
                " Look for defects elsewhere.\n\n"
                + briefs.quoted("files", "\n".join(f"- {path}" for path in sorted(taken)))
            )
    return "\n\n".join(parts) + "\n"


def _tests(tools: Tools) -> str:
    project = tools.config.project
    where = f"Tests live under {', '.join(project.test_paths)}"
    if tools.config.sandbox.kind == "github":
        return (
            f"{where}. Nothing can be built or run here: GitHub does it once your change is a pull"
            " request. So change only what you can check by reading, and add a test for it."
        )
    return f"{where} and run with `{' '.join(project.test)}`."


def _suspicion(suspect: Suspect) -> str:
    about = f"{suspect.title}\n{', '.join(suspect.paths)}\n{suspect.reason}"
    return (
        "## Examine this suspicion\n\nAnother session read the code and suspects the defect"
        " below. It may be wrong. Work on this one only.\n\n" + briefs.quoted("suspicion", about)
    )


def _dismiss(state: State, detail: str) -> State:
    """Go on to the next suspect. Without one, the run found nothing."""
    rest = (state.get("suspects") or [])[1:]
    if rest:
        return {"suspects": rest, "attempt": 0, "feedback": "", "finding": None, "candidate": None}
    return _end("clean", detail)


def _end(outcome: str, detail: str) -> State:
    return {"outcome": outcome, "detail": detail}
