"""Agents for the CI and the CD of a project: one mends a failure, one looks for what is weak, one
sets up what is missing.

Each is a session like any other, on a branch of its own, and ends in a pull request. It is begun
when the owner taps, or by an automation that they switched on for failures.
"""

import contextlib
import json
import re
from typing import Annotated, Any, Literal

from pydantic import Field, StringConstraints, TypeAdapter, ValidationError
from starlette.requests import Request
from starlette.responses import JSONResponse, Response
from starlette.routing import Route

from touchstone import ci_briefs, ci_faults, ci_log
from touchstone.ci_briefs import Failed, Gap
from touchstone.ci_pages import shown
from touchstone.config import ConfigError, Effort
from touchstone.control import helpers
from touchstone.control.automations import Failure
from touchstone.control.helpers import Helper, Helpers, Task
from touchstone.control.routes import Control
from touchstone.control.sessions import Begin
from touchstone.conventions import Work
from touchstone.forge import ForgeError
from touchstone.gate import Gate
from touchstone.providers import Providers
from touchstone.records import Record
from touchstone.serving import Desk

#: From this share of an allowance on, nothing is begun by itself.
_SPENT = 0.8
_FOUND = re.compile(r"```findings\s*\n(.*?)\n?```", re.DOTALL)
#: The kind of each session, where it is not one that mends something.
_KINDS = {"audit": "AUDIT", "set_up": "BUILD"}
_MOST = 20
#: Characters of a log that go along.
_LOG = 6_000


class Finding(Record):
    title: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=300)]
    detail: Annotated[str, StringConstraints(max_length=4_000)] = ""
    file: Annotated[str, StringConstraints(max_length=300)] = ""
    weight: Literal["high", "medium", "low"] = "medium"


class Asked(Record):
    """What the app sends: what is to be done, and who does it, as for any session."""

    task: Task
    machine: Annotated[str, StringConstraints(min_length=1, max_length=60)]
    #: The run to mend, and one job of it. 0: whichever failed first.
    run: Annotated[int, Field(ge=0)] = 0
    job: Annotated[int, Field(ge=0)] = 0
    gap: Gap | None = None
    finding: Finding | None = None
    provider: Literal["", "claude", "codex"] = ""
    mode: Literal["plan", "edits", "auto"] = "auto"
    name: Annotated[str, StringConstraints(pattern=r"^[\w.:-]*$", max_length=80)] = ""
    effort: Effort = ""


def failed(desk: Desk, repository: str, run: int, job: int = 0) -> Failed:
    """What is known of a run that failed, its log included."""
    actions = desk.actions
    jobs = [
        each
        for each in actions.jobs(repository, run).jobs or ()
        if each.state in ("failed", "unstarted") and job in (0, each.id)
    ]
    known = actions.read((repository,))[repository].workflows or ()
    flow = next((each for each in known if each.id == run), None)
    if not jobs and (flow is None or flow.state not in ("failed", "unstarted")):
        raise ConfigError("nothing of this run has failed")
    log, notes = None, ()
    if jobs:
        with contextlib.suppress(ForgeError):
            notes = actions.notes(repository, jobs[0].id)
        if jobs[0].state == "failed":
            with contextlib.suppress(ForgeError):
                log = actions.log(repository, jobs[0].id)
    return Failed(
        workflow=flow.name if flow else "",
        branch=flow.branch if flow else "",
        commit=flow.commit if flow else "",
        url=flow.url if flow else f"https://github.com/{repository}/actions/runs/{run}",
        jobs=tuple(each.name for each in jobs),
        step=jobs[0].step if jobs else "",
        faults=ci_faults.read(log, notes) if log or notes else (),
        log=ci_log.matters(log, _LOG) if log else "",
    )


def findings(said: str) -> tuple[Finding, ...]:
    """What an audit found, from the last block of what it said. What is no finding is left out."""
    blocks = _FOUND.findall(said)
    try:
        told = json.loads(blocks[-1]) if blocks else []
    except ValueError:
        return ()
    found = []
    for each in told[:_MOST] if isinstance(told, list) else ():
        with contextlib.suppress(ValidationError):
            found.append(Finding.model_validate(each))
    return tuple(found)


def failures(desk: Desk, repository: str) -> tuple[Failure, ...]:
    """What failed on the default branch or while it was deployed, as far as it is known now."""
    told = desk.actions.read((repository,))[repository]
    found = []
    for run in told.workflows or ():
        if run.proposed or run.state not in ("failed", "unstarted") or not run.finished:
            continue
        if not run.faults:
            # Why it failed is being asked. Without that nobody knows who can help.
            continue
        first = run.faults[0]
        hopeless = {"owner": "only its owner can help", "again": "it only has to run again"}
        passed = desk.actions.passed(repository, run.path)
        found.append(
            Failure(
                repository=repository,
                run=run.id,
                workflow=run.path or run.name,
                ended=run.finished,
                passed=passed,
                hopeless=hopeless.get(first.who, ""),
            )
        )
    # Such a session ends in a pull request that nobody asked for.
    if found and (why := desk.why_not_alone(repository)):
        return tuple(each.model_copy(update={"hopeless": each.hopeless or why}) for each in found)
    return tuple(found)


def routes(desk: Desk, control: Control, providers: Providers, gate: Gate) -> list[Route]:
    kept = Helpers(control.place("ci.sqlite"))
    control.outbox.listeners.append(kept.settled)

    def spent(provider: str) -> str:
        for each in providers.told():
            if each.id == provider and any(window.used >= _SPENT for window in each.windows):
                return f"{each.name} has little left of its allowance"
        return ""

    def mark(machine: str, provider: str, session: str, task: str = "mend") -> None:
        """What kind of work it is, known before anybody reads it."""
        labels, kind = control.sessions.labels, _KINDS.get(task, "PATCH")
        before = labels.of(machine, provider, session)
        if not before.category:
            labels.put(machine, provider, session, before.model_copy(update={"category": kind}))

    kept.begun = mark
    control.automations.begun = mark
    control.automations.failures = lambda repository: failures(desk, repository)
    control.automations.brief = lambda repository, run, words: ci_briefs.mend(
        failed(desk, repository, run), words
    )
    control.automations.spent = spent

    def text_of(repository: str, asked: Asked) -> tuple[str, str, str]:
        """What the session is told, what its branch is called after, and what it is about."""
        match asked.task:
            case "mend" if asked.run:
                told = failed(desk, repository, asked.run, asked.job)
                return ci_briefs.mend(told), told.workflow or "run", told.workflow
            case "audit":
                return ci_briefs.audit(), "ci audit", ""
            case "set_up" if asked.gap:
                return ci_briefs.set_up(asked.gap), f"set up {asked.gap}", asked.gap
            case "finding" if asked.finding:
                one = asked.finding
                return ci_briefs.hand_on(one.title, one.detail, one.file), one.title, one.title
        raise ConfigError("this was not understood")

    def begin(request: Request, body: bytes, by: str) -> Response:
        if not control.settings.sessions:
            raise ConfigError("sessions are switched off in machines.toml")
        repository, asked = shown(desk, request), Asked.model_validate_json(body)
        text, topic, about = text_of(repository, asked)
        is_audit = asked.task == "audit"
        wish = Begin(
            text=text,
            mode=asked.mode,
            name=asked.name,
            effort=asked.effort,
            provider=asked.provider,
            repository=repository,
            # One that only reads needs no branch.
            apart=not is_audit,
            work=None
            if is_audit
            else Work(type="feat" if asked.task == "set_up" else "fix", scope="ci", topic=topic),
        )
        control.note(by, f"ci {asked.task}", f"{repository} {asked.run or about}".strip())
        made = control.outbox.put(asked.machine, wish, "", "")
        helper = Helper(
            at=helpers.now(),
            repository=repository,
            task=asked.task,
            run=asked.run,
            about=about[:300],
            machine=asked.machine,
            provider=control.provider(asked.machine, asked.provider),
            session=made.get("id", ""),
        )
        kept.add(helper, made.get("waiting"))
        if helper.session:
            mark(helper.machine, helper.provider, helper.session, helper.task)
        return JSONResponse(made, 201 if "id" in made else 202)

    def told(_: Request) -> dict[str, Any]:
        own = [*kept.told(), *control.automations.helpers()] if control.settings.sessions else []
        latest = sorted(own, key=lambda each: each.at, reverse=True)
        return {"helpers": [each.model_dump(mode="json") for each in latest]}

    def found(request: Request) -> Response:
        at = request.path_params
        said = control.sessions.read(at["machine"], at["provider"], at["session"], None, None)
        words = [each.get("text", "") for each in said["items"] if each["kind"] == "text"]
        listed = findings("\n".join(words))
        return JSONResponse({"findings": TypeAdapter(tuple[Finding, ...]).dump_python(listed)})

    return [
        Route("/v1/helpers", gate.read(told)),
        Route(
            "/v1/helpers/{machine}/{provider}/{session}/findings",
            gate.guarded(found),
        ),
        Route("/v1/repositories/{owner}/{name}/helpers", gate.writing(begin), methods=["POST"]),
    ]
