"""What Touchstone and GitHub Actions are doing, over HTTP, for the phone app.

It reads, sets tasks where a project allows that, and makes a new project when
its owner says so. Nothing else can be changed from here. It listens only to
this machine. `tailscale serve` passes on what comes from the owner's other
devices and says in a header who asks; it removes that header from what it
receives, so nobody else can claim it.
"""

import datetime as dt
import json
import sys
import threading
import time
from collections import Counter
from collections.abc import Awaitable, Callable, Iterable, Mapping, Sequence
from dataclasses import dataclass, field, replace
from pathlib import Path
from typing import Any, Literal

from starlette.applications import Starlette
from starlette.middleware import Middleware
from starlette.middleware.gzip import GZipMiddleware
from starlette.middleware.trustedhost import TrustedHostMiddleware
from starlette.requests import Request
from starlette.responses import JSONResponse, Response
from starlette.routing import Route

from touchstone import choices, development, results, runner, subjects
from touchstone.actions import Actions, Activity, Kept
from touchstone.audit import Audit
from touchstone.choices import Choice, Part
from touchstone.ci_jobs import Jobs
from touchstone.config import REQUEST, Config, ConfigError
from touchstone.development import Development
from touchstone.founding import NewProject, found
from touchstone.gate import Gate
from touchstone.journal import OPEN
from touchstone.machine import hosted, states_directory
from touchstone.permissions import Actor
from touchstone.progress import Progress, latest
from touchstone.records import Record, Task
from touchstone.relations import Need, needs
from touchstone.steps.tools import Tools
from touchstone.workspace import WorkspaceError

HOST = "127.0.0.1"
#: The names this machine and its tailnet go by. Another name means that a web
#: page has led a browser here.
_HOSTS = [HOST, "localhost", "*.ts.net"]
#: Seconds the count of searched files is kept, which takes Git to work out.
_COUNTED = 60
#: Seconds the list of projects counts where only their names and addresses matter.
_KNOWN = 5
_RUNS = 20
#: A project with fewer commits in so many weeks is a side one, until its owner says otherwise.
_LATELY, _MUCH = 4, 20
#: Runs of one repository that are looked through, and how many of each agent are shown.
_LOOKED, _EACH = 40, 6
_BROKEN = "its touchstone.toml has a mistake; touchstone doctor says which"


class Searched(Record):
    loop: str
    searched: int
    total: int


class Period(Record):
    """One usage window of the subscription, as a session last heard of it."""

    name: str
    used: float
    seen: str
    limit: float


class Waiting(Record):
    """A pull request that is open, and whether a person has to decide about it."""

    title: str
    number: int
    url: str
    decide: bool
    reason: str
    #: The agent that raised it.
    agent: str
    #: When Touchstone last heard of it.
    heard: str
    #: How its checks stand, or empty where nobody knows.
    checks: str = ""


class Subject(Record):
    """What an agent looks for, and how far it has got with it."""

    id: str
    title: str
    focus: str
    is_on: bool
    #: Whether the owner wrote it.
    is_own: bool
    searched: int = 0
    total: int = 0
    #: When a run last took it up. Empty: none has.
    begun: str = ""


class Staff(Record):
    author: Choice
    reviewer: Choice
    scout: Choice | None = None
    spare: Choice | None = None
    #: The roles whose model was chosen from the app, and not in the project's settings.
    chosen: tuple[Part, ...] = ()


class Agent(Record):
    """A loop of a repository, as the app calls it. It is there before it ever ran."""

    name: str
    source: str
    subjects: tuple[Subject, ...] = ()


class Repository(Record):
    """`watched`: Touchstone works on it, and not only GitHub Actions."""

    repository: str
    watched: bool
    agents: tuple[Agent, ...] = ()
    #: Whether the app may set tasks here.
    takes_tasks: bool = False
    #: Whether it merges by itself what has passed everything.
    merges: bool = False
    #: Whether it goes on without a person, whatever a change touches.
    alone: bool = False
    #: Whether updates of packages are merged by themselves once their checks pass.
    upgrades: bool = False
    #: Tasks no run has taken up, the oldest first.
    tasks: tuple[Task, ...] = ()
    #: The latest runs of each agent, those that go on included.
    runs: tuple[Progress, ...] = ()
    pulls: tuple[Waiting, ...] = ()
    searched: tuple[Searched, ...] = ()
    allowance: tuple[Period, ...] = ()
    #: Who works here, by role, with what the owner chose from the app.
    models: Staff | None = None
    actions: Activity = Activity()
    #: Missing until GitHub has answered once.
    development: Development | None = None
    #: Why there is no newer answer about that.
    unread: str = ""
    #: When GitHub said the older of the two. Missing until it has answered both.
    read: str | None = None
    problem: str = ""


class Wish(Record):
    """What the app sends to set a task: words, or an agent to run once."""

    text: str = ""
    agent: str = REQUEST


class NewSubject(Record):
    title: str
    focus: str


class Switch(Record):
    is_on: bool


Shelf = Literal["main", "side", "hidden"]


class Placed(Record):
    shelf: Shelf


class Project(Record):
    """What a person calls one thing, in one repository or several."""

    name: str
    #: Where its owner keeps it. A hidden one is not asked about at GitHub.
    shelf: Shelf = "main"
    repositories: tuple[Repository, ...]
    #: What its repositories use of others that are shown.
    needs: tuple[Need, ...] = ()


@dataclass(slots=True)
class _Seen:
    """The checkouts by what their configuration says now."""

    open: list[tuple[Path, Tools]] = field(default_factory=list)
    #: Not to be shown, whoever else names them.
    hidden: set[str] = field(default_factory=set)
    #: Their configuration cannot be read, so that nobody knows whether they may be shown.
    broken: set[str] = field(default_factory=set)


@dataclass(slots=True)
class Desk:
    """What the answers are made from."""

    checkouts: tuple[Path, ...]
    #: Further repositories to show the Actions of: `owner/name`, or `owner/*`.
    others: tuple[str, ...] = ()
    #: Repositories that are one project, by its name. Any other is one of its own.
    groups: Mapping[str, tuple[str, ...]] = field(default_factory=dict)
    actions: Actions = field(default_factory=Actions)
    #: The file with where each project is kept. Missing: beside the state of all projects. The
    #: repositories that were made from here are in `founded.json` next to it.
    kept: Path | None = None
    _told: dict[Path, str] = field(default_factory=dict)
    _counted: dict[Path, tuple[float, dict[str, tuple[Subject, ...]]]] = field(default_factory=dict)
    _known: tuple[float, tuple[Project, ...]] = (float("-inf"), ())
    _lock: threading.Lock = field(default_factory=threading.Lock)

    def projects(self) -> tuple[Project, ...]:
        """Those with something going on first, then by name."""
        seen = self._look()
        found = self._watched(seen)
        names = self._names(seen)
        project_of, shelves = self.naming(seen), self._shelves()
        asked = tuple(name for name in names if shelves.get(project_of(name)) != "hidden")
        active = self.actions.read(asked)
        along = self.actions.development(asked)
        made = {
            name: _with_github(
                found.get(name) or Repository(repository=name, watched=False),
                active.get(name, Activity()),
                along.get(name, Kept()),
            )
            for name in names
        } | {
            name: Repository(repository=name, watched=True, problem=_BROKEN) for name in seen.broken
        }
        needed = _needs([made[name] for name in asked if name in made], project_of)
        members: dict[str, list[Repository]] = {}
        for name in self._ordered(made):
            members.setdefault(project_of(name), []).append(made[name])
        projects = [
            Project(
                name=name,
                shelf=shelves.get(name) or _usual(all_),
                repositories=tuple(all_),
                needs=tuple(n for each in all_ for n in needed.get(each.repository, ())),
            )
            for name, all_ in members.items()
        ]
        return tuple(
            sorted(
                projects,
                key=lambda each: (not any(map(_busy, each.repositories)), each.name.casefold()),
            )
        )

    def lately(self) -> tuple[Project, ...]:
        """The same a few seconds ago, for those who only want to know which there are."""
        at, known = self._known
        if time.monotonic() - at > _KNOWN:
            self._known = (time.monotonic(), known := self.projects())
        return known

    def place(self, project: str, shelf: Shelf) -> None:
        """Keep a project where its owner wants it."""
        if project not in set(map(self.naming(), self._names(self._look()))):
            raise ConfigError("there is no such project")
        with self._lock:
            self._keep(self._kept_in, self._shelves() | {project: shelf})

    def found(self, new: NewProject) -> str:
        """Make a repository, and show it from now on."""
        made = found(new)
        with self._lock:
            self._keep(self._founded_in, list(dict.fromkeys((*self._founded(), made))))
            self._known = (float("-inf"), ())
        return made

    @property
    def _kept_in(self) -> Path:
        return self.kept or states_directory() / "shelves.json"

    @property
    def _founded_in(self) -> Path:
        return self._kept_in.with_name("founded.json")

    @staticmethod
    def _keep(path: Path, what: Any) -> None:
        path.parent.mkdir(parents=True, exist_ok=True)
        new = path.with_suffix(".new")
        new.write_text(json.dumps(what, indent=2), encoding="utf-8")
        new.replace(path)

    def _shelves(self) -> dict[str, Shelf]:
        try:
            return json.loads(self._kept_in.read_text())
        except FileNotFoundError, ValueError:
            return {}

    def _founded(self) -> list[str]:
        try:
            return json.loads(self._founded_in.read_text())
        except FileNotFoundError, ValueError:
            return []

    def naming(self, seen: _Seen | None = None) -> Callable[[str], str]:
        """Which project a repository belongs to."""
        seen = seen or self._look()
        groups = {name: group for group, names in self.groups.items() for name in names}
        alone = [name for name in {*self._names(seen), *seen.broken} if name not in groups]
        plain = Counter(name.partition("/")[2] for name in alone)

        def project_of(repository: str) -> str:
            name = repository.partition("/")[2]
            # A group or the repository of somebody else may have the plain name too.
            is_plain = name not in self.groups and plain[name] <= 1
            return groups.get(repository) or (name if is_plain else repository)

        return project_of

    def _ordered(self, names: Iterable[str]) -> list[str]:
        """In a group as the operator wrote them, since the first one stands for it."""
        given = [name for repositories in self.groups.values() for name in repositories]
        place = {name: at for at, name in enumerate(given)}
        return sorted(names, key=lambda name: place.get(name, len(place)))

    def _names(self, seen: _Seen) -> dict[str, None]:
        names = dict.fromkeys(tools.config.project.repository for _, tools in seen.open)
        for name in (*self.others, *self._founded()):
            owner, _, rest = name.partition("/")
            names.update(dict.fromkeys(self.actions.of(owner) if rest == "*" else (name,)))
        for repositories in self.groups.values():
            names.update(dict.fromkeys(repositories))
        return {name: None for name in names if name not in seen.hidden | seen.broken}

    def icon(self, name: str) -> bytes | None:
        """Nothing for a project that is not shown, too."""
        return self.actions.icon(name) if name in self._names(self._look()) else b""

    def jobs(self, name: str, run: int) -> Jobs | None:
        """Of one workflow run. Nothing for a project that is not shown."""
        return self.actions.jobs(name, run) if self.shows(name) else None

    def shows(self, name: str) -> bool:
        """Whether a repository is one of those that are shown."""
        return name in self._names(self._look())

    def runs(self) -> list[tuple[str, Progress]]:
        """The latest runs of all projects, the newest first."""
        found = [
            (tools.config.project.repository, run)
            for _, tools in self._open()
            for run in latest(tools.journal, _RUNS)
        ]
        return sorted(found, key=lambda each: each[1].started, reverse=True)[: 2 * _RUNS]

    def results(self, days: int) -> dict[str, list[dict[str, Any]]]:
        return {
            tools.config.project.repository: results.measure(tools.journal, days)
            for _, tools in self._open()
        }

    def set_task(self, repository: str, wish: Wish, by: str) -> Task:
        return runner.set_task(self._tools(repository, by), wish.text, loop=wish.agent)

    def withdraw(self, repository: str, task: str, by: str) -> bool:
        return runner.withdraw(self._tools(repository, by), task)

    def switch(self, repository: str, agent: str, subject: str, by: str, *, is_on: bool) -> None:
        tools = self._tools(repository, by)
        runner.require(tools, "task", f"{agent}/{subject} {'on' if is_on else 'off'}")
        subjects.switch(tools.config, tools.journal, agent, subject, is_on=is_on)
        self._counted.clear()

    def add_subject(self, repository: str, agent: str, new: NewSubject, by: str) -> str:
        tools = self._tools(repository, by)
        runner.require(tools, "task", f"{agent} looks for {new.title[:60]}")
        made = subjects.add(tools.config, tools.journal, agent, new.title, new.focus)
        self._counted.clear()
        return made

    def remove_subject(self, repository: str, agent: str, subject: str, by: str) -> bool:
        tools = self._tools(repository, by)
        runner.require(tools, "task", f"{agent}/{subject} removed")
        self._counted.clear()
        return subjects.remove(tools.config, tools.journal, agent, subject)

    def choose(self, repository: str, part: Part, choice: Choice | None, by: str) -> None:
        tools = self._tools(repository, by)
        said = f"{choice.provider} {choice.name} {choice.effort}".strip() if choice else "as set up"
        runner.require(tools, "task", f"{part} by {said}")
        choices.choose(repository, part, choice)

    def note(self, by: str, action: str, target: str) -> None:
        """Keep a record of what is about no single project."""
        path = self.kept.parent if self.kept else states_directory()
        Audit(path / "choices.sqlite").record(Actor(channel="app", name=by), action, target)

    def _tools(self, repository: str, by: str) -> Tools:
        for _, tools in self._open():
            if tools.config.project.repository == repository:
                return replace(tools, actor=Actor(channel="app", name=by))
        raise ConfigError("Touchstone does not work on this repository")

    def _open(self) -> list[tuple[Path, Tools]]:
        """The projects that may be shown."""
        return self._look().open

    def why_not_alone(self, repository: str) -> str:
        """Why nothing may be opened there without a person, or nothing. Only a project with
        rules of its own forbids it. One whose rules cannot be read allows nothing."""
        seen = self._look()
        if repository in seen.broken or repository in seen.hidden:
            return "its touchstone.toml does not allow it"
        for _, tools in seen.open:
            if tools.config.project.repository == repository:
                return tools.config.permissions.why_not("unattended", "publish")
        return ""

    def _look(self) -> _Seen:
        seen = _Seen()
        for root in self.checkouts:
            try:
                tools = runner.assemble(root, Actor(channel="app", name="app"))
            except ConfigError as error:
                seen.broken.add(hosted(root) or root.name)
                # Somebody looks every few seconds, and the log needs it once.
                if self._told.get(root) != str(error):
                    self._told[root] = str(error)
                    print(f"touchstone: {error}", file=sys.stderr)
                continue
            self._told.pop(root, None)
            if tools.config.permissions.why_not("app", "read"):
                seen.hidden.add(tools.config.project.repository)
            else:
                seen.open.append((root, tools))
        return seen

    def _watched(self, seen: _Seen) -> dict[str, Repository]:
        found = {}
        for root, tools in seen.open:
            name = tools.config.project.repository
            count: Counter[str] = Counter()
            runs = []
            for run in latest(tools.journal, _LOOKED):
                count[run.loop] += 1
                if count[run.loop] <= _EACH:
                    runs.append(run)
            about = self._subjects(root, tools)
            found[name] = Repository(
                repository=name,
                watched=True,
                agents=tuple(
                    Agent(name=loop, source=each.source, subjects=about.get(loop, ()))
                    for loop, each in tools.config.loop.items()
                ),
                takes_tasks=not tools.config.permissions.why_not("app", "task"),
                merges=not tools.config.permissions.why_not("unattended", "merge"),
                alone=tools.config.permissions.asks_nobody,
                upgrades=tools.config.upgrades.automatic,
                tasks=tools.journal.queued(),
                runs=tuple(runs),
                pulls=_pulls(tools),
                searched=tuple(
                    Searched(
                        loop=loop,
                        searched=sum(each.searched for each in all_ if each.is_on),
                        total=sum(each.total for each in all_ if each.is_on),
                    )
                    for loop, all_ in about.items()
                    if any(each.total for each in all_)
                ),
                allowance=tuple(
                    Period(
                        name=row["period"],
                        used=row["used"],
                        seen=row["seen"],
                        limit=tools.config.model.max_usage,
                    )
                    for row in tools.journal.allowance()
                ),
                models=_staff(tools.config),
            )
        return found

    def _subjects(self, root: Path, tools: Tools) -> dict[str, tuple[Subject, ...]]:
        """What each agent looks for here, and how much of the code it has searched for it."""
        with self._lock:
            at, counted = self._counted.get(root, (0.0, {}))
            if at and time.monotonic() - at < _COUNTED:
                return counted
            try:
                base = tools.workspace.seen()
                files, recent = tools.workspace.files(base), tools.workspace.recent(base)
            except WorkspaceError:
                # Nothing was fetched yet, so there is nothing to count.
                return {}
            counted = {
                loop: self._counted_for(tools, loop, files, recent)
                for loop, each in tools.config.loop.items()
                if each.source == "code"
            }
            self._counted[root] = (time.monotonic(), counted)
            return counted

    @staticmethod
    def _counted_for(
        tools: Tools, loop: str, files: Mapping[str, str], recent: Sequence[str]
    ) -> tuple[Subject, ...]:
        kept, found = tools.journal.subjects(loop), []
        for each in subjects.chosen(tools.config, tools.journal, loop, files):
            about = each.subject
            scope = subjects.scope(tools.config, about, files)
            standing = tools.coverage.standing(subjects.key(loop, about.id), scope, recent)
            found.append(
                Subject(
                    id=about.id,
                    title=about.title,
                    focus=about.focus,
                    is_on=each.is_on,
                    is_own=each.is_own,
                    searched=standing.searched,
                    total=standing.searched + len(standing.left),
                    begun=kept[about.id].begun if about.id in kept else "",
                )
            )
        return tuple(found)


def build(desk: Desk, gate: Gate, more: Sequence[Route] = ()) -> Starlette:
    """`more` is what the service does besides, under the same gate."""

    def set_task(request: Request, body: bytes, by: str) -> Response:
        task = desk.set_task(_name(request), Wish.model_validate_json(body), by)
        return JSONResponse(_plain(task), 201)

    def withdraw(request: Request, _: bytes, by: str) -> Response:
        if desk.withdraw(_name(request), request.path_params["task"], by):
            return Response(status_code=204)
        return JSONResponse({"problem": "a run has begun with this task, or it is gone"}, 409)

    def switch(request: Request, body: bytes, by: str) -> Response:
        wish, at = Switch.model_validate_json(body), request.path_params
        desk.switch(_name(request), at["agent"], at["subject"], by, is_on=wish.is_on)
        return Response(status_code=204)

    def add_subject(request: Request, body: bytes, by: str) -> Response:
        new = NewSubject.model_validate_json(body)
        made = desk.add_subject(_name(request), request.path_params["agent"], new, by)
        return JSONResponse({"id": made}, 201)

    def remove_subject(request: Request, _: bytes, by: str) -> Response:
        at = request.path_params
        gone = desk.remove_subject(_name(request), at["agent"], at["subject"], by)
        return Response(status_code=204) if gone else JSONResponse({"problem": "it is gone"}, 409)

    def place(request: Request, body: bytes, _: str) -> Response:
        desk.place(request.path_params["project"], Placed.model_validate_json(body).shelf)
        return Response(status_code=204)

    def make(_: Request, body: bytes, by: str) -> Response:
        return JSONResponse({"id": desk.found(NewProject.model_validate_json(body))}, 201)

    def projects(request: Request) -> dict[str, Any]:
        return {"projects": [_plain(each) for each in desk.projects()]}

    def icon(request: Request) -> Response:
        found = desk.icon(_name(request))
        if found is None:
            return JSONResponse({"problem": "GitHub has not answered yet"}, 503)
        if not found:
            return JSONResponse({"problem": "there is no icon"}, 404)
        headers = {"Cache-Control": "private, max-age=86400", "X-Content-Type-Options": "nosniff"}
        return Response(found, media_type="image/png", headers=headers)

    def jobs(request: Request) -> Response:
        found = desk.jobs(_name(request), request.path_params["run"])
        if found is None:
            return JSONResponse({"problem": "this repository is not shown"}, 404)
        return JSONResponse(_plain(found))

    def runs(request: Request) -> dict[str, Any]:
        project_of = desk.naming()
        return {
            "runs": [
                {"project": project_of(name), "repository": name} | _plain(run)
                for name, run in desk.runs()
            ]
        }

    def measured(request: Request) -> dict[str, Any]:
        days = request.query_params.get("days", "30")
        days = min(int(days), 365) if days.isdecimal() and int(days) else 30
        found, project_of = desk.results(days), desk.naming()
        return {
            "days": days,
            "results": [
                {"project": project_of(name), "repository": name} | each
                for name in found
                for each in found[name]
            ],
        }

    async def failed(request: Request, error: Exception) -> Response:
        return JSONResponse({"problem": "this could not be read"}, 500)

    handlers: dict[Any, Callable[[Request, Exception], Awaitable[Response]]] = {500: failed}
    return Starlette(
        routes=[
            Route("/v1/projects", gate.read(projects, parts="projects", passing=_passing)),
            Route("/v1/projects", gate.writing(make), methods=["POST"]),
            Route("/v1/repositories/{owner}/{name}/icon", gate.guarded(icon)),
            Route("/v1/repositories/{owner}/{name}/workflows/{run:int}/jobs", gate.guarded(jobs)),
            Route(
                "/v1/repositories/{owner}/{name}/tasks", gate.writing(set_task), methods=["POST"]
            ),
            Route(
                "/v1/repositories/{owner}/{name}/tasks/{task}",
                gate.writing(withdraw),
                methods=["DELETE"],
            ),
            Route(
                "/v1/repositories/{owner}/{name}/agents/{agent}/subjects",
                gate.writing(add_subject),
                methods=["POST"],
            ),
            Route(
                "/v1/repositories/{owner}/{name}/agents/{agent}/subjects/{subject}",
                gate.writing(switch),
                methods=["POST"],
            ),
            Route(
                "/v1/repositories/{owner}/{name}/agents/{agent}/subjects/{subject}",
                gate.writing(remove_subject),
                methods=["DELETE"],
            ),
            Route("/v1/projects/{project:path}/shelf", gate.writing(place), methods=["POST"]),
            Route("/v1/runs", gate.read(runs)),
            Route("/v1/results", gate.read(measured)),
            *more,
        ],
        middleware=[
            Middleware(TrustedHostMiddleware, allowed_hosts=_HOSTS, www_redirect=False),
            # A list of projects is a sixth of its size on the way to the phone.
            Middleware(GZipMiddleware, minimum_size=1000, compresslevel=5),
        ],
        exception_handlers=handlers,
    )


def _passing(project: dict[str, Any]) -> dict[str, Any]:
    """A project without when GitHub was asked about it, which changes though nothing else does."""
    return project | {
        "repositories": [
            each | {"read": None, "actions": each["actions"] | {"at": None}}
            for each in project["repositories"]
        ]
    }


def _needs(
    repositories: list[Repository], project_of: Callable[[str], str]
) -> dict[str, tuple[Need, ...]]:
    along = {each.repository: each.development for each in repositories if each.development}
    return needs(
        {name: each.relations for name, each in along.items()},
        {name: each.releases[0].version for name, each in along.items() if each.releases},
        project_of,
    )


def _staff(config: Config) -> Staff:
    models = choices.applied(config).model
    found = {
        part: Choice(provider=each.provider, name=each.name, effort=each.effort)
        for part in ("author", "reviewer", "scout", "spare")
        if (each := getattr(models, part))
    }
    return Staff.model_validate(found | {"chosen": choices.chosen(config.project.repository)})


def _usual(repositories: list[Repository]) -> Shelf:
    """Where a project belongs that nobody has put anywhere: what is worked on comes first."""
    along = [each.development for each in repositories if each.development]
    lately = sum(week.commits for each in along for week in each.weeks[-_LATELY:])
    is_main = any(each.watched for each in repositories) or not along or lately >= _MUCH
    return "main" if is_main else "side"


def _name(request: Request) -> str:
    return f"{request.path_params['owner']}/{request.path_params['name']}"


def _busy(repository: Repository) -> bool:
    going = any(run.outcome is None for run in repository.runs)
    return going or any(each.finished is None for each in repository.actions.workflows or ())


def _with_github(repository: Repository, active: Activity, along: Kept) -> Repository:
    """Adds what GitHub says, which also knows best which pull requests are still open."""
    times = (active.at, along.at)
    changes = {
        "actions": active,
        # Those that are over are for whoever worked on them, and nothing that a project shows.
        "development": along.value.model_copy(update={"over": ()}) if along.value else None,
        "unread": along.problem,
        "read": min(each for each in times if each) if all(times) else None,
    }
    if along.value and along.at:
        open_ = {change.number: change for change in along.value.open}
        is_whole = len(open_) < development.OPEN
        read = dt.datetime.fromisoformat(along.at)
        changes["pulls"] = tuple(
            pull.model_copy(
                update={"checks": open_[pull.number].checks if pull.number in open_ else ""}
            )
            for pull in repository.pulls
            if pull.number in open_ or not is_whole or dt.datetime.fromisoformat(pull.heard) > read
        )
    return repository.model_copy(update=changes)


def _pulls(tools: Tools) -> tuple[Waiting, ...]:
    repository = tools.config.project.repository
    return tuple(
        Waiting(
            title=known.title,
            number=known.pull,
            url=f"https://github.com/{repository}/pull/{known.pull}",
            decide=known.state == "waiting",
            reason=known.reason,
            agent=known.loop,
            heard=known.updated,
        )
        for known in tools.journal.known()
        if known.pull and known.state in OPEN
    )


def _plain(record: Record) -> dict[str, Any]:
    return record.model_dump(mode="json")
