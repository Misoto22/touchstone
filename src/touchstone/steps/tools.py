"""What the steps work with, assembled once per run."""

import datetime as dt
import functools
import hashlib
import secrets
from collections.abc import Callable
from dataclasses import dataclass, replace
from pathlib import Path
from typing import Any, Protocol, TypedDict

from touchstone import briefs, conventions, subjects
from touchstone.audit import Audit
from touchstone.command import Result
from touchstone.config import Command, Config
from touchstone.conversation import Check, Conversation, Update
from touchstone.coverage import Coverage
from touchstone.engines import Engine, Session
from touchstone.journal import Journal, Known, Step
from touchstone.memory import Memory
from touchstone.permissions import Actor, Role
from touchstone.records import Candidate, Finding
from touchstone.sandbox import Sandbox
from touchstone.toolbox import Desk
from touchstone.usage import Usage
from touchstone.workspace import Workspace


class Forge(Protocol):
    def find(self, branch: str) -> dict[str, Any] | None: ...
    def open(
        self, *, branch: str, base: str, title: str, body: str, draft: bool
    ) -> dict[str, Any]: ...
    def pull(self, number: int) -> dict[str, Any]: ...
    def ready(self, number: int) -> None: ...
    def close(self, number: int) -> None: ...
    def login(self) -> str: ...
    def level(self, login: str) -> str: ...
    def conversation(self, number: int) -> Conversation: ...
    def broken(self, commit: str) -> tuple[Check, ...]: ...
    def log(self, check: Check) -> str | None: ...
    def comment(self, number: int, body: str) -> None: ...
    def updates(self) -> tuple[Update, ...]: ...
    def merge(self, number: int, head: str) -> None: ...
    def unready(self, number: int) -> None: ...
    def findings(self, known: tuple[Known, ...]) -> tuple[Known, ...]: ...


@dataclass(frozen=True, slots=True)
class Tools:
    config: Config
    workspace: Workspace
    engine: Engine
    forge: Forge
    journal: Journal
    memory: Memory
    sandbox: Sandbox
    coverage: Coverage
    audit: Audit
    #: Who asked for what is going on.
    actor: Actor
    #: Who commits.
    identity: tuple[str, str] = ("Touchstone", "touchstone@users.noreply.github.com")


class State(TypedDict, total=False):
    """Plain JSON values, so that a checkpoint or another machine can carry them.

    Steps turn them back into records, which validates them again.
    """

    run: str
    loop: str
    rehearsal: bool
    base: str
    #: What a person asked for. Missing: a loop looks for its own work.
    task: dict[str, Any] | None
    #: What of its loop's subjects the run looks for.
    subject: str
    #: Places still to examine. `None` leaves the search to the author.
    suspects: list[dict[str, Any]] | None
    #: Failed checks this run is about, each with a mark of how it fails.
    failures: dict[str, str]
    #: Sessions the author has had for the finding at hand.
    attempt: int
    #: What was wrong with the last attempt. Empty: nothing, or nothing to mend.
    feedback: str
    finding: dict[str, Any] | None
    candidate: dict[str, Any] | None
    proof: dict[str, Any] | None
    review: dict[str, Any] | None
    published: dict[str, Any]
    #: The pull request that this run follows up on. Missing: it is about something new.
    pull: dict[str, Any] | None
    #: How a rehearsed follow-up ended when it had nothing to publish.
    ending: dict[str, str] | None
    decision: dict[str, str]
    #: Set once the run is over, or waits for a person.
    outcome: str
    detail: str


class Paused(Exception):
    """The login has no allowance left. The run goes on from this step later."""

    def __init__(self, role: Role, session: Session) -> None:
        super().__init__(session.failure)
        self.role = role
        self.session = session


def session(
    tools: Tools, run: str, role: Role, task: str, tree: Path, brief: briefs.Brief | None = None
) -> Session:
    """One model session at a desk of its own. Raises `Paused` at a usage limit."""
    config = tools.config
    desk = Desk(
        run=run,
        role=role,
        tree=tree,
        project=config.project,
        sandbox=config.sandbox,
        memory=config.memory,
        permissions=config.permissions,
        journal=tools.journal.path,
        calls=config.model.of(role).calls,
    )
    rules = conventions.of_repository(config.project.repository)
    wording = briefs.text(brief or role) + rules.for_role(role)
    try:
        done = tools.engine.session(wording, task, desk)
    finally:
        # A session that was cut short cannot stop the tests it had started.
        tools.sandbox.clear(tree)
    tools.journal.note_allowance(done.allowance)
    done = replace(done, brief=briefs.digest(wording))
    _count(config, done)
    model = Actor(channel=tools.actor.channel, name=f"model:{role}")
    for call in done.calls:
        if call.refusal:
            tools.audit.record(model, call.tool, call.target, allowed=False, reason=call.refusal)
    if done.exhausted:
        raise Paused(role, done)
    return done


def _count(config: Config, done: Session) -> None:
    """Our sessions leave no record with the programs, so they are counted here."""
    if done.provider and done.tokens:
        now, name = dt.datetime.now(dt.UTC), config.project.repository.partition("/")[2]
        Usage().add(done.provider, done.model, name, done.tokens, now, secrets.token_hex(8))


def focus(tools: Tools, state: State) -> str:
    """What a run is about, in the words given to the models."""
    loop = state["loop"]
    if loop in tools.config.loop and tools.config.loop[loop].source == "code":
        return subjects.current(
            tools.config, tools.journal, loop, state.get("subject", subjects.MAIN)
        ).focus
    return tools.config.find(loop).focus


def spent(name: str, done: Session, result: str, detail: str) -> Step:
    """The record of a step that ran a model."""
    return Step(
        name,
        result,
        detail,
        model=done.model,
        brief=done.brief,
        cost=done.cost,
        tokens_in=done.tokens_in,
        tokens_out=done.tokens_out,
        calls=done.calls,
    )


def forbidden(tools: Tools, candidate: Candidate) -> str:
    """What the change does that no model may do, or nothing. Kept in the audit log."""
    found = "; ".join(tools.config.permissions.files.violations(candidate))
    if found:
        model = Actor(channel=tools.actor.channel, name="model:author")
        paths = ", ".join(candidate.paths)[:200]
        tools.audit.record(model, "change", paths, allowed=False, reason=found)
    return found


def trusted(tools: Tools) -> Callable[[str], bool]:
    """Whether the word of a GitHub account counts: that of whoever could approve."""

    @functools.cache
    def may(login: str) -> bool:
        return not tools.config.permissions.why_not_approver(login, tools.forge.level(login))

    return may


def retry(tools: Tools, state: State, feedback: str) -> State:
    """Send the finding back to its author, if it has an attempt left."""
    return {"feedback": feedback} if state["attempt"] < tools.config.limits.attempts else {}


def give_up(tools: Tools, state: State, outcome: str, detail: str) -> State:
    """End the run without a usable change, and remember the finding as settled."""
    if not state.get("pull"):
        # A pull request that is followed up stays open, whatever came of it.
        finding = Finding.model_validate(state["finding"])
        paths = Candidate.model_validate(state["candidate"]).paths
        tools.journal.settle(state["run"], finding, paths, outcome, detail)
    return {"outcome": outcome, "detail": detail}


def project(tools: Tools, tree: Path, command: Command) -> Result:
    """Run one of the project's own commands. It gets no credential and no network."""
    return tools.sandbox.run(command, tree=tree, timeout=tools.config.project.timeout)


#: Files that say which packages a setup installs.
_LOCKS = {
    *("uv.lock", "poetry.lock", "requirements.txt", "package-lock.json", "pnpm-lock.yaml"),
    *("yarn.lock", "bun.lock", "Cargo.lock", "go.sum", "Gemfile.lock"),
}


def warm_up(tools: Tools, base: str) -> None:
    """Download once what every setup of this run needs."""
    project = tools.config.project
    if (
        tools.config.sandbox.kind == "github"
        or not project.setup
        or tools.sandbox.is_warm(name := _warm(tools, base))
    ):
        return
    with tools.workspace.tree(base) as tree:
        tools.sandbox.warm(project.setup, tree=tree, name=name, timeout=project.timeout)


def _warm(tools: Tools, base: str) -> str:
    """Names what is downloaded for a commit: another lock file means another name."""
    files = tools.workspace.files(base)
    locks = sorted((path, files[path]) for path in files if path.split("/")[-1] in _LOCKS)
    about = (tools.config.sandbox.image, tools.config.project.setup, locks)
    digest = hashlib.sha256(repr(about).encode()).hexdigest()[:16]
    return f"{tools.config.project.repository.replace('/', '--').lower()}-{digest}"


def prepare(tools: Tools, tree: Path, base: str) -> str:
    """Run the project's setup. Returns why it failed, or nothing."""
    if tools.config.sandbox.kind == "github":
        return ""
    warm = _warm(tools, base) if tools.config.project.setup else ""
    for command in tools.config.project.setup:
        timeout = tools.config.project.timeout
        result = tools.sandbox.run(command, tree=tree, timeout=timeout, setup=True, warm=warm)
        if not result.ok:
            return f"`{' '.join(command)}` {ending(result)}"
    return ""


def ending(result: Result) -> str:
    """How a command ended, without its output, which can hold anything."""
    return "ran out of time" if result.timed_out else f"exited with {result.code}"
