"""Starting a run on this machine, and continuing one that stopped or waits."""

import dataclasses
import datetime as dt
import fcntl
import hashlib
import json
import secrets
import sqlite3
from collections.abc import Iterator
from contextlib import closing, contextmanager
from pathlib import Path
from typing import Any, Literal

from langgraph.checkpoint.sqlite import SqliteSaver
from langgraph.types import Command

from touchstone import choices, graph, trace, upgrading
from touchstone.audit import Audit
from touchstone.command import run as run_command
from touchstone.config import REQUEST, UPGRADE, ConfigError
from touchstone.conversation import news
from touchstone.coverage import Coverage
from touchstone.engines.choice import Engines
from touchstone.forge import ForgeError, GitHub
from touchstone.journal import OPEN, Journal
from touchstone.machine import configuration, state_directory
from touchstone.memory import Memory, RecallError
from touchstone.permissions import PERSONAL, Action, Actor, PermissionDenied
from touchstone.policy import unfit, why_not_merge
from touchstone.records import Candidate, Finding, Proof, Pull, Review, Task
from touchstone.sandbox import Sandbox, SandboxError
from touchstone.steps.follow_up import request
from touchstone.steps.observe import learn
from touchstone.steps.tools import Paused, State, Tools, trusted
from touchstone.workspace import Workspace, WorkspaceError

#: Steps a run can take before it counts as going in circles. The longest sound
#: run examines five suspects and mends one of them four times.
_STEPS = 60
#: Characters in a task, as its record allows, and tasks that can wait at once.
_LONGEST, _QUEUE = 4000, 20


class Busy(RuntimeError):
    """Another run holds this repository's state."""


def repository(start: Path) -> Path:
    result = run_command(["git", "rev-parse", "--show-toplevel"], cwd=start)
    if not result.ok:
        raise ConfigError(f"{start} is not inside a Git repository")
    return Path(result.stdout.strip())


def assemble(root: Path, actor: Actor) -> Tools:
    config = configuration(root)
    state = state_directory(config)
    journal = Journal(state / "journal.sqlite")
    return Tools(
        config=config,
        workspace=Workspace(root, config.project.branch, state / "trees"),
        engine=Engines(config),
        forge=GitHub(config.project.repository, config.project.branch),
        journal=journal,
        memory=Memory(journal.path, config.memory),
        sandbox=Sandbox(config.sandbox),
        coverage=Coverage(journal.path),
        audit=Audit(journal.path),
        actor=actor,
    )


def _note_rules(tools: Tools) -> None:
    """Keep in the log under which rules a run started, whenever they changed."""
    rules = tools.config.permissions.model_dump_json()
    digest = hashlib.sha256(rules.encode()).hexdigest()[:12]
    if tools.audit.latest("rules") != digest:
        tools.audit.record(tools.actor, "rules", digest, reason=rules)


def require(tools: Tools, action: Action, target: str = "") -> None:
    """Refuse what the actor may not do, and keep a record either way."""
    _note_rules(tools)
    permissions, actor = tools.config.permissions, tools.actor
    why = permissions.why_not(actor.channel, action)
    if not why and action in PERSONAL:
        # The account that GitHub will see, whatever the machine calls its user.
        actor = actor.model_copy(update={"name": tools.forge.login()})
        why = permissions.why_not_approver(actor.name, tools.forge.level(actor.name))
    tools.audit.record(actor, action, target, allowed=not why, reason=why)
    if why:
        raise PermissionDenied(why)


def start(tools: Tools, loop: str, *, rehearsal: bool = False) -> State:
    if loop not in tools.config.loop:
        known = ", ".join(sorted(tools.config.loop))
        raise ConfigError(f"there is no loop {loop!r}; the configuration has {known}")
    state = State(run=secrets.token_hex(6), loop=loop, rehearsal=rehearsal)
    require(tools, "rehearse" if rehearsal else "publish", f"{loop} {state['run']}")
    with _exclusive(state_directory(tools.config)):
        _clear(tools)
        tools.journal.start(state["run"], loop)
        return _drive(tools, state["run"], state)


def set_task(tools: Tools, text: str = "", *, loop: str = REQUEST) -> Task:
    """Queue what a person asks for, or one run of a loop. `take` carries it out."""
    text = text.strip()
    if loop == UPGRADE:
        require(tools, "task", f"{loop} {text[:80]}")
        return upgrading.choose(tools, text)
    if loop == REQUEST and not text:
        raise ConfigError("say what is to be done")
    if loop != REQUEST and (loop not in tools.config.loop or text):
        raise ConfigError(f"{loop!r} is not a loop that can run by itself")
    if len(text) > _LONGEST:
        raise ConfigError(f"a task has room for {_LONGEST} characters")
    queued = tools.journal.queued()
    same = next((task for task in queued if loop == task.loop != REQUEST), None)
    if len(queued) >= _QUEUE and not same:
        raise ConfigError(f"{_QUEUE} tasks wait already")
    require(tools, "task", f"{loop} {text[:80]}".strip())
    # Told twice to run, a loop still runs once.
    return same or tools.journal.queue(loop, text, tools.actor.name)


def withdraw(tools: Tools, task: str) -> bool:
    """Take back a task before a run has begun with it."""
    require(tools, "task", f"withdraw {task}")
    return tools.journal.withdraw(task)


def take(tools: Tools) -> State | None:
    """Carry out the oldest task. `None`: there is none."""
    with _exclusive(state_directory(tools.config)):
        queued = [task for task in tools.journal.queued() if task.loop != UPGRADE]
        if queued:
            _clear(tools)
        for task in queued:
            run = secrets.token_hex(6)
            require(tools, "publish", f"{task.loop} {run}")
            if not tools.journal.take(task.id, run):
                continue
            state = State(run=run, loop=task.loop)
            if task.loop == REQUEST:
                state["task"] = task.model_dump(mode="json")
            return _drive(tools, run, state)
    return None


def recover(tools: Tools) -> State | None:
    """Continue a run whose process was killed, as by a restart. `None`: there is none.

    Once for each run: what brought the machine down might do so again.
    """
    with _exclusive(state_directory(tools.config)):
        while run := tools.journal.interrupted():
            require(tools, "publish", run)
            _clear(tools)
            # Kept while it goes on. Cut short again, it is left to a person.
            tools.journal.finish(run, "error", "its process was killed")
            if _has_checkpoint(tools, run):
                return _drive(tools, run, None)
            # Killed before anything was kept, so there is only its task to save.
            tools.journal.give_back(run)
    return None


def follow_up(tools: Tools, *, rehearsal: bool = False) -> State | None:
    """Take up the oldest open pull request that has an objection nobody dealt with.

    Looking costs no model. The answer is `None` when there is nothing to do.
    """
    with _exclusive(state_directory(tools.config)):
        learn(tools)
        for known in reversed(tools.journal.known()):
            if known.state not in OPEN or known.pull is None:
                continue
            talk = tools.forge.conversation(known.pull)
            limit = tools.config.limits.follow_ups
            found = news(talk, tools.identity[1], limit, trusted(tools))
            source = talk.origin
            if found is None or source is None:
                continue
            asked = request(tools, found)
            if not asked:
                continue
            run = secrets.token_hex(6)
            require(tools, "rehearse" if rehearsal else "publish", f"{talk.url} {run}")
            pull = Pull(
                number=talk.number,
                branch=talk.branch,
                head=talk.head,
                base=talk.base,
                request=asked,
                checked=not talk.running,
                seen=tuple(comment.id for comment in found.comments),
            )
            state = State(
                run=run,
                loop=source.loop,
                rehearsal=rehearsal,
                pull=pull.model_dump(mode="json"),
                finding=source.finding.model_dump(mode="json"),
            )
            _clear(tools)
            tools.journal.start(run, source.loop, pull.number)
            return _drive(tools, run, state)
    return None


def settle(tools: Tools) -> State | None:
    """Where nobody is asked any more, end the oldest run that still waits for a person."""
    if not tools.config.permissions.asks_nobody:
        return None
    with _exclusive(state_directory(tools.config)):
        run = tools.journal.oldest("waiting")
        if not run:
            return None
        require(tools, "publish", run)
        state = waiting(tools, run)
        if not state.get("published"):
            # Its checkpoint is gone, so there is nothing to carry out.
            tools.journal.finish(run, "stale", "what it waited with was not kept")
            return None
        why = unfit(Review.model_validate(state["review"]) if state.get("review") else None)
        rules = "the rules of the project ask nobody"
        answer = {"answer": "close" if why else "approve", "reason": why or rules}
        return _drive(tools, run, Command(resume=answer))


def drop(tools: Tools) -> str:
    """Where nobody is asked, close the oldest change that cannot be merged as it is.

    It conflicts with the default branch, or its checks still fail after every
    follow-up. It would hold its files for good. Empty: there is none.
    """
    rules = tools.config.permissions
    if not rules.asks_nobody or rules.why_not(tools.actor.channel, "publish"):
        return ""
    with _exclusive(state_directory(tools.config)):
        for known in reversed(tools.journal.known()):
            if known.state not in OPEN or known.pull is None:
                continue
            talk = tools.forge.conversation(known.pull)
            if not talk.open or talk.foreign or talk.committers != {tools.identity[1]}:
                continue
            tried = len(talk.replies) >= tools.config.limits.follow_ups
            if tools.forge.pull(known.pull).get("mergeable_state") == "dirty":
                why = "it conflicts with the default branch"
            elif tried and talk.failing and not talk.running:
                why = "its checks still fail after every follow-up"
            else:
                continue
            require(tools, "publish", f"close {talk.url}")
            tools.forge.comment(talk.number, f"Closed by Touchstone: {why}.")
            tools.forge.close(talk.number)
            tools.journal.adopt(dataclasses.replace(known, state="closed", reason=why))
            return f"{talk.url}: {why}"
    return ""


def merge(tools: Tools) -> str:
    """Merge the oldest change that is ready and has passed everything. Empty: there is none."""
    if tools.config.permissions.why_not(tools.actor.channel, "merge"):
        return ""
    with _exclusive(state_directory(tools.config)):
        for known in reversed(tools.journal.known()):
            if known.state != "proposed" or known.pull is None:
                continue
            talk = tools.forge.conversation(known.pull)
            pull = tools.forge.pull(known.pull)
            last = dt.datetime.fromisoformat(pull["updated_at"])
            quiet = (dt.datetime.now(dt.UTC) - last).total_seconds()
            standing = pull.get("mergeable_state") or ""
            if why_not_merge(talk, tools.identity[1], standing, quiet, trusted(tools)):
                continue
            require(tools, "merge", f"{talk.url} {talk.head[:12]}")
            tools.forge.merge(talk.number, talk.head)
            reason = "its checks passed, and it needed no decision"
            tools.journal.adopt(dataclasses.replace(known, state="merged", reason=reason))
            return talk.url
    return ""


def upgrade(tools: Tools) -> str:
    """Merge the next update of a package that is ready. Empty: there is none."""
    if tools.config.permissions.why_not(tools.actor.channel, "merge"):
        return ""
    with _exclusive(state_directory(tools.config)):
        found = upgrading.upgrade(tools)
        if not found:
            return ""
        talk, update = found
        require(tools, "merge", f"{talk.url} {talk.head[:12]}")
        tools.forge.merge(talk.number, talk.head)
        upgrading.merged(tools, update)
        return talk.url


def resume(tools: Tools, run: str) -> State:
    """Continue a run that an error or a crash cut short, from the step it was in."""
    with _exclusive(state_directory(tools.config)):
        outcome = _outcome(tools, run)
        if outcome not in (None, "error", "paused"):
            raise ConfigError(f"run {run} is over: {outcome}")
        if not _has_checkpoint(tools, run):
            raise ConfigError(f"run {run} was killed before anything was kept; start a new one")
        # Nobody knows yet whether it will publish, so it takes the stronger right.
        require(tools, "publish", run)
        _clear(tools)
        return _drive(tools, run, None)


def answer(
    tools: Tools, run: str, decision: Literal["approve", "close"], reason: str = ""
) -> State:
    with _exclusive(state_directory(tools.config)):
        if _outcome(tools, run) != "waiting":
            raise ConfigError(f"run {run} is not waiting for an answer")
        require(tools, decision, run)
        return _drive(tools, run, Command(resume={"answer": decision, "reason": reason}))


def waiting(tools: Tools, run: str) -> State:
    """What a run that waits for a person is about."""
    if _outcome(tools, run) != "waiting":
        raise ConfigError(f"run {run} is not waiting for an answer")
    checkpoints = state_directory(tools.config) / "checkpoints.sqlite"
    with closing(sqlite3.connect(checkpoints, check_same_thread=False)) as connection:
        work = graph.build(tools, SqliteSaver(connection))
        return State(**work.get_state({"configurable": {"thread_id": run}}).values)


def export(state: State, path: Path) -> None:
    """Write a rehearsed change to a file, for `publish_exported` on another machine."""
    kept = ("run", "loop", "finding", "candidate", "proof", "review", "pull", "ending")
    path.write_text(json.dumps({key: state.get(key) for key in kept}), encoding="utf-8")


def publish_exported(tools: Tools, path: Path) -> State:
    """Publish a change that a run elsewhere prepared. No model and no project code runs.

    The file is checked like any other input, and the reasons to involve a
    person are worked out again here.
    """
    try:
        raw = json.loads(path.read_text(encoding="utf-8"))
        state = State(
            run=secrets.token_hex(6),
            loop=str(raw["loop"]),
            finding=Finding.model_validate(raw["finding"]).model_dump(mode="json"),
            review=Review.model_validate(raw["review"]).model_dump(mode="json")
            if raw["review"]
            else None,
        )
        pull = Pull.model_validate(raw["pull"]) if raw["pull"] else None
        if pull:
            state["pull"] = pull.model_dump(mode="json")
        if pull and raw["ending"]:
            # Nothing came of it, and the pull request only gets its answer.
            state["outcome"] = str(raw["ending"]["outcome"])
            state["detail"] = str(raw["ending"]["detail"])
        else:
            candidate = Candidate.model_validate(raw["candidate"])
            state["candidate"] = candidate.model_dump(mode="json")
            state["proof"] = Proof.model_validate(raw["proof"]).model_dump(mode="json")
    except OSError, ValueError, KeyError, TypeError:
        raise ConfigError(f"{path} does not hold a change to publish") from None
    require(tools, "publish", state["run"])
    with _exclusive(state_directory(tools.config)):
        tools.journal.start(state["run"], state["loop"], pull.number if pull else None)
        return _drive(tools, state["run"], state)


def _clear(tools: Tools) -> None:
    """Tidy up after a run that was killed. The lock says that no run is going on."""
    tools.sandbox.clear(tools.workspace.place)
    tools.workspace.clear()


def _outcome(tools: Tools, run: str) -> str | None:
    found = tools.journal.outcome(run)
    if found is None:
        raise ConfigError(f"there is no run {run}")
    return found[0]


def _has_checkpoint(tools: Tools, run: str) -> bool:
    checkpoints = state_directory(tools.config) / "checkpoints.sqlite"
    with closing(sqlite3.connect(checkpoints, check_same_thread=False)) as connection:
        saver = SqliteSaver(connection)
        return saver.get_tuple({"configurable": {"thread_id": run}}) is not None


def _drive(tools: Tools, run: str, begin: Any) -> State:
    """Let the graph work, and always write down how it went."""
    # One choice of models for a whole run, which the app may have made since this was set up.
    tools = dataclasses.replace(tools, config=choices.applied(tools.config))
    settings = {"configurable": {"thread_id": run}, "recursion_limit": _STEPS}
    checkpoints = state_directory(tools.config) / "checkpoints.sqlite"
    try:
        with (
            closing(sqlite3.connect(checkpoints, check_same_thread=False)) as connection,
            trace.span("run", run=run),
        ):
            work = graph.build(tools, SqliteSaver(connection))
            work.invoke(begin, settings)
            state = State(**work.get_state(settings).values)
            if state.get("pull") and state.get("published"):
                # A decision about the earlier change would be about nothing now.
                for earlier in tools.journal.supersede(run):
                    work.checkpointer.delete_thread(earlier)
            if state["outcome"] != "waiting":
                # Nothing continues from here, and a checkpoint holds whole patches.
                work.checkpointer.delete_thread(run)
    except Paused as pause:
        tools.journal.finish(run, "paused", str(pause))
        return State(run=run, outcome="paused", detail=str(pause))
    except (WorkspaceError, ForgeError, SandboxError, RecallError) as error:
        tools.journal.finish(run, "error", str(error))
        return State(run=run, outcome="error", detail=str(error))
    except BaseException as error:
        # Named, so that a run cut short never looks like one still going.
        tools.journal.finish(run, "error", type(error).__name__)
        raise
    tools.journal.finish(run, state["outcome"], state["detail"])
    return state


@contextmanager
def _exclusive(directory: Path) -> Iterator[None]:
    """One run at a time for each repository. The lock ends with the process."""
    directory.mkdir(parents=True, exist_ok=True)
    with (directory / "lock").open("w") as handle:
        try:
            fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise Busy("another run is in progress for this repository") from None
        yield
