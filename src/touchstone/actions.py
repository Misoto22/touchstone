"""What GitHub says of a repository: what its Actions do, how far they are, and its icon.

Read through the operator's `gh`, whose allowance of requests is also theirs.
So nothing is asked unless somebody looks, and then with the tag of the last
answer: GitHub does not count an answer that has not changed.
"""

import base64
import datetime as dt
import json
import re
import statistics
import threading
import time
from collections.abc import Callable, Mapping
from concurrent.futures import Future, ThreadPoolExecutor, wait
from dataclasses import dataclass, field
from typing import Any, Literal
from urllib.parse import quote

from pydantic import Field

from touchstone import (
    ci_deploys,
    ci_faults,
    ci_files,
    ci_jobs,
    ci_log,
    ci_plan,
    development,
    parts,
    pulls,
    relations,
)
from touchstone.ci_faults import Fault
from touchstone.ci_files import Flow
from touchstone.ci_jobs import Job, Jobs, Step
from touchstone.ci_log import Log
from touchstone.ci_plan import Planned
from touchstone.development import Development
from touchstone.forge import ForgeError, gh
from touchstone.icons import PNG, best
from touchstone.parts import Part
from touchstone.pulls import Brief, Found
from touchstone.records import Record
from touchstone.relations import Told

#: Seconds before something is asked again: while it runs, while it rests, after
#: a failure, and when few requests are left.
_BUSY, _IDLE, _FAILED, _SCARCE = 5, 30, 60, 300
_RESERVE = 500
#: Seconds somebody who asks for the first time waits for GitHub, where nothing can be told before.
_PATIENCE = 4
_PAST = 24
#: Of a hundred jobs each. A matrix makes at most 256.
_PAGES = 5
_REPOSITORIES = 600
_DEVELOPMENT = 180
#: A pull request that is over, and the branch of a session that has gone on since it was asked.
_OVER, _SPOKEN = 300, 10
_ICON = 24 * 3600
#: The files of the workflows, which change seldom and decide nothing that cannot wait.
_FLOWS = 1800
#: Its versions and environments, which somebody looks at before choosing one.
_OFFERED = 30
#: What a run was planned to do never changes, and how long its jobs take only slowly. The runs
#: before, from which the latter is told.
_PLANNED, _USUAL, _BEFORE = 24 * 3600, 3600, 5
#: The logs that are kept, each of a job that is over and so will never have another.
_LOGS = 8
_NOTE = 600
_BRANCH = 3600
_RECENT = dt.timedelta(days=30)
_CONCLUSIONS = {"success": "passed", "neutral": "passed", "failure": "failed"} | {
    "timed_out": "failed",
    "startup_failure": "unstarted",
}
#: Runs for a tag have its name where others have their branch.
_VERSION = re.compile(r"v?\d+\.\d+")


class Workflow(Record):
    """One run of a workflow. Steps of jobs that wait for other jobs are not known yet."""

    id: int
    name: str
    title: str
    branch: str
    url: str
    #: Of a pull request or another branch: it tells nothing of the project as it stands.
    proposed: bool
    #: `unstarted`: it was to run, and no machine took it, for example without credit.
    state: Literal["queued", "running", "passed", "failed", "cancelled", "unstarted"]
    started: str
    finished: str | None
    done: int = 0
    total: int = 0
    #: The step that is running now.
    now: str = ""
    #: Seconds its runs that passed have usually taken lately.
    usual: float | None = None
    #: Whether it brings something to people. Missing: its file has not been read yet.
    delivers: bool | None = None
    #: The commit it is about.
    commit: str = ""
    #: What started it, such as `push` or `schedule`.
    event: str = ""
    #: Its file, and empty for what GitHub does by itself.
    path: str = ""
    #: Why it failed or never began, the most pressing first. Empty: it did not, or it is not
    #: known yet.
    faults: tuple[Fault, ...] = ()


class Ended(Record):
    """A run that is over: enough of it to draw how it has gone lately."""

    id: int
    state: Literal["passed", "failed", "cancelled", "unstarted"]
    started: str
    seconds: float


class Activity(Record):
    """`workflows` is missing until GitHub has answered once."""

    #: What goes on, and the latest run of each workflow that rests.
    workflows: tuple[Workflow, ...] | None = None
    #: The latest runs of all workflows, newest first.
    past: tuple[Ended, ...] = ()
    #: When each workflow last went well on the default branch, by its file.
    passed: dict[str, str] = Field(default_factory=dict, exclude=True)
    #: The files of its workflows. Missing: not read yet, which is not the same as none.
    flows: tuple[Flow, ...] | None = None
    problem: str = ""
    #: When GitHub answered last.
    at: str | None = None


@dataclass(frozen=True, slots=True)
class Answer:
    status: int
    tag: str
    left: int | None
    body: str


def ask(path: str, tag: str) -> Answer:
    """One request through `gh`, which has several ways to be signed in."""
    since = ("-H", f"If-None-Match: {tag}") if tag else ()
    result = gh("api", "--include", *since, path, timeout=20)
    head, _, body = result.stdout.replace("\r\n", "\n").partition("\n\n")
    first, _, rest = head.partition("\n")
    if not first.startswith("HTTP/"):
        raise ForgeError(f"gh api failed: {result.tail()}")
    pairs = (line.partition(":") for line in rest.splitlines())
    headers = {name.strip().lower(): value.strip() for name, _, value in pairs}
    # Searching has a small allowance of its own, which says nothing about this one.
    core = headers.get("x-ratelimit-resource") == "core"
    left = headers.get("x-ratelimit-remaining", "") if core else ""
    return Answer(
        int(first.split()[1]), headers.get("etag", ""), int(left) if left.isdigit() else None, body
    )


def query(text: str, variables: Mapping[str, str]) -> dict[str, Any]:
    """One GraphQL request. What the account may not see comes back as null."""
    asked = json.dumps({"query": text, "variables": dict(variables)})
    result = gh("api", "graphql", "--input", "-", stdin=asked, timeout=20)
    try:
        found = json.loads(result.stdout)["data"]
    except ValueError, KeyError, TypeError:
        found = None
    if not found:
        raise ForgeError(f"gh api failed: {result.tail()}")
    return found


@dataclass(slots=True)
class Kept:
    """The last answer, why there is no newer one, and when it came."""

    value: Any = None
    problem: str = ""
    at: str | None = None
    due: float = 0
    asking: Future[None] | None = None


@dataclass(frozen=True, slots=True)
class Plan:
    workflow: int = 0
    stages: tuple[Planned, ...] = ()


@dataclass(slots=True)
class Actions:
    """Keeps the latest answers. One for all repositories, used by many threads."""

    ask: Callable[[str, str], Answer] = ask
    query: Callable[[str, Mapping[str, str]], dict[str, Any]] = query
    clock: Callable[[], float] = time.monotonic
    _kept: dict[str, Kept] = field(default_factory=dict)
    _tags: dict[str, tuple[str, Any]] = field(default_factory=dict)
    _branches: dict[str, tuple[float, str]] = field(default_factory=dict)
    #: The parts of each repository and what it needs, and the commit they were told from.
    _made: dict[str, tuple[str, tuple[Part, ...], Told]] = field(default_factory=dict)
    _logs: dict[tuple[str, int], Log] = field(default_factory=dict)
    _left: int = 5000
    _lock: threading.Lock = field(default_factory=threading.Lock)
    _pool: ThreadPoolExecutor = field(default_factory=lambda: ThreadPoolExecutor(8, "actions"))

    def read(self, repositories: tuple[str, ...]) -> dict[str, Activity]:
        """What is known now. What is old is asked for, and shows the next time."""
        found = self._read(
            {name: lambda name=name: self._activity(name) for name in repositories},
            lambda value: (
                _BUSY if any(each.finished is None for each in value.workflows) else _IDLE
            ),
            patience=0,
        )
        flows = self._read(
            {f"{name} flows": lambda name=name: self._flows(name) for name in repositories},
            lambda _: _FLOWS,
            patience=0,
        )
        ill = {
            f"{name} faults {run.id}": (name, run)
            for name, each in found.items()
            for run in (each.value.workflows or () if each.value else ())
            if run.state in ("failed", "unstarted") and not run.proposed
        }
        told = self._read(
            {key: lambda at=at: self._faults(at[0], at[1].id) for key, at in ill.items()},
            # It stays as it ended. Whoever runs it again makes it one that goes on.
            lambda _: _PLANNED,
            patience=0,
        )
        why = {at[1].id: told[key].value or () for key, at in ill.items()}
        return {
            name: _with_files(
                each.value or Activity(), flows[f"{name} flows"].value, why
            ).model_copy(update={"problem": each.problem, "at": each.at})
            for name, each in found.items()
        }

    def jobs(self, repository: str, run: int) -> Jobs:
        """What one run of a workflow consists of, and what is still to come."""
        key, plan_key = f"{repository} run {run}", f"{repository} plan {run}"
        # Both are on their way before either is waited for.
        plans = {plan_key: lambda: self._plan(repository, run)}
        self._read(plans, lambda _: _PLANNED, patience=0)
        kept = self._read(
            {key: lambda: self._jobs(repository, run)},
            # A run that is over can only be begun again.
            lambda found: _BUSY if not found or any(map(_is_open, ci_jobs.read(found))) else _IDLE,
        )[key]
        if kept.value is None:
            return Jobs(problem=kept.problem, at=kept.at)
        plan: Plan = self._read(plans, lambda _: _PLANNED)[plan_key].value or Plan()
        usual: dict[str, float] = {}
        if plan.workflow:
            usual_key = f"{repository} usual {plan.workflow}"
            work = {usual_key: lambda: self._usual(repository, plan.workflow)}
            usual = self._read(work, lambda _: _USUAL, patience=0)[usual_key].value or {}
        jobs = ci_jobs.read(kept.value)
        return Jobs(
            jobs=jobs,
            stages=ci_plan.put_together(plan.stages, jobs, usual),
            problem=kept.problem,
            at=kept.at,
        )

    def steps(self, repository: str, run: int, job: int) -> tuple[Step, ...] | None:
        """What one job does, as it was told with the others of its run."""
        self.jobs(repository, run)
        found = self._kept[f"{repository} run {run}"].value or ()
        return next((ci_jobs.steps(each) for each in found if each["id"] == job), None)

    def notes(self, repository: str, job: int) -> tuple[str, ...]:
        """What GitHub says of a job beside its log, such as why no machine took it."""
        path = f"repos/{repository}/check-runs/{job}/annotations?per_page=20"
        said = [str(each.get("message") or "") for each in self._get(path, keep=False)]
        return tuple(dict.fromkeys(each[:_NOTE] for each in said if each))

    def _faults(self, repository: str, run: int) -> tuple[Fault, ...]:
        """Why the first job that failed did so. The others mostly failed with it."""
        found = self._jobs(repository, run)
        jobs = [each for each in ci_jobs.read(found) if each.state in ("failed", "unstarted")]
        if not jobs:
            # Its file was not taken, so that there are no jobs at all.
            return ()
        job, log = jobs[0], None
        if job.state == "failed":
            try:
                log = self.log(repository, job.id)
            except ForgeError:
                # It is gone after a while. What GitHub noted stays.
                log = None
        return ci_faults.read(log, self.notes(repository, job.id))

    def log(self, repository: str, job: int) -> Log:
        """What a job wrote, which GitHub gives only once it is over."""
        with self._lock:
            known = self._logs.get((repository, job))
        if known:
            return known
        answer = self.ask(f"repos/{repository}/actions/jobs/{job}/logs", "")
        if answer.status != 200:
            raise ForgeError(
                "GitHub has no log of it"
                if answer.status in (404, 410)
                else f"GitHub answered {answer.status}"
            )
        log = ci_log.read(answer.body)
        with self._lock:
            self._logs[repository, job] = log
            while len(self._logs) > _LOGS:
                self._logs.pop(next(iter(self._logs)))
        return log

    def offered(self, repository: str) -> tuple[Kept, tuple[Flow, ...] | None]:
        """What could be deployed of it, and the files of its workflows."""
        key, flows = f"{repository} deploys", f"{repository} flows"
        found = self._read(
            {key: lambda: self._offered(repository), flows: lambda: self._flows(repository)},
            lambda _: _OFFERED,
        )
        return found[key], found[flows].value

    def between(self, repository: str, base: str, head: str) -> ci_deploys.Between:
        """What came between two versions. Two that are the same have nothing between them."""
        path = f"repos/{repository}/compare/{quote(base)}...{quote(head)}?per_page=100"
        return ci_deploys.between(self._get(path))

    def waiting(self, repository: str, run: int) -> list[dict[str, Any]]:
        """The environments that a run waits for a yes to."""
        path = f"repos/{repository}/actions/runs/{run}/pending_deployments"
        return self._get(path, keep=False)

    def again(self, repository: str) -> None:
        """Something was done to it, so what is known of its runs is old."""
        with self._lock:
            for key, kept in self._kept.items():
                if key == repository or key.startswith(f"{repository} run "):
                    kept.due = 0

    def passed(self, repository: str, path: str) -> str:
        """When a workflow last went well on the default branch, or nothing."""
        kept = self._kept.get(repository)
        return (kept.value.passed if kept and kept.value else {}).get(path, "")

    def development(self, repositories: tuple[str, ...]) -> dict[str, Kept]:
        """How each comes along: a `Development`, or None until GitHub has answered."""
        found = self._read(
            {
                f"{name} development": lambda name=name: self._development(name)
                for name in repositories
            },
            lambda _: _DEVELOPMENT,
            patience=0,
        )
        return {name: found[f"{name} development"] for name in repositories}

    def pull_of(self, repository: str, branch: str, spoken: float = 0) -> Kept:
        """The pull request of a branch: a `Found`, or None until GitHub has answered.

        `spoken` is when its session last did something, in seconds since 1970. It may have opened
        one, so that what was said before that does not count for long.
        """
        key = _pull_key(repository, branch)
        with self._lock:
            kept = self._kept.get(key)
            if kept and kept.at and not kept.problem:
                said = _time(kept.at).timestamp()
                if spoken > said:
                    kept.due = min(kept.due, self.clock() + _SPOKEN - (time.time() - said))
        return self._read(
            {key: lambda: pulls.read(self._of_branch(repository, branch), branch)},
            _rest_of,
            patience=0,
        )[key]

    def known_pulls(self) -> dict[tuple[str, str], Brief]:
        """What is known already of all branches, by repository in small letters and branch."""
        with self._lock:
            known = [(key, kept.value, kept.at or "") for key, kept in self._kept.items()]
        found: dict[tuple[str, str], tuple[str, Brief]] = {}
        for key, value, at in known:
            if not isinstance(value, Development):
                continue
            name = key.removesuffix(" development")
            usual = self._branches.get(name, (0.0, ""))[1]
            for branch, brief in pulls.briefs(value):
                if branch != usual:
                    found[name.casefold(), branch] = at, brief
        for key, value, at in known:
            if not isinstance(value, Found):
                continue
            name, _, branch = key.partition(" pull ")
            place = (name.casefold(), branch)
            if value.pull and at >= found.get(place, ("",))[0]:
                shown = value.pull.model_dump(include=set(Brief.model_fields))
                found[place] = at, Brief.model_validate(shown)
        return {place: brief for place, (_, brief) in found.items()}

    def ask_again(self, repository: str, branch: str) -> None:
        """Something was done with it, so that nothing known before counts any more."""
        with self._lock:
            for key in (_pull_key(repository, branch), f"{repository} development"):
                if kept := self._kept.get(key):
                    kept.due = 0
                    if kept.asking:
                        # What is on its way was asked before, and may say how it was before.
                        kept.asking.add_done_callback(lambda _, kept=kept: _let_go(kept))

    def _of_branch(self, repository: str, branch: str) -> dict[str, Any]:
        asked = development.named(repository) | {"branch": branch}
        return self.query(pulls.QUERY, asked)["repository"]

    def of(self, owner: str) -> tuple[str, ...]:
        """The repositories of an account that somebody pushed to lately."""
        found = self._read({f"{owner}/*": lambda: self._owned(owner)}, lambda _: _REPOSITORIES)
        return found[f"{owner}/*"].value or ()

    def icon(self, repository: str) -> bytes | None:
        """A PNG, nothing where the repository has none, or None while GitHub has not answered."""
        key = f"{repository} icon"
        return self._read({key: lambda: self._icon(repository)}, lambda _: _ICON)[key].value

    def remember(self) -> Any:
        """What was said of each repository. Pictures and single runs are soon asked for again."""
        with self._lock:
            known = {key: kept for key, kept in self._kept.items() if kept.at}
        return {
            "told": {
                key: {"value": kept.value.model_dump(mode="json"), "at": kept.at}
                for key, kept in known.items()
                if isinstance(kept.value, (Activity, Development))
            },
            "flows": {
                key: [each.model_dump(mode="json") for each in kept.value or ()]
                for key, kept in known.items()
                if key.endswith(" flows") and kept.value is not None
            },
            "owned": {key: list(kept.value) for key, kept in known.items() if key.endswith("/*")},
            "branches": {name: branch for name, (_, branch) in self._branches.items()},
            "made": {
                name: [commit, [each.model_dump(mode="json") for each in made], told.model_dump()]
                for name, (commit, made, told) in self._made.items()
            },
        }

    def restore(self, told: Any) -> None:
        now = self.clock()
        kept = {
            key: Kept(
                (Development if key.endswith(" development") else Activity).model_validate(
                    each["value"]
                ),
                at=each["at"],
                due=now,
            )
            for key, each in told["told"].items()
        } | {key: Kept(tuple(names), due=now) for key, names in told["owned"].items()}
        kept |= {
            key: Kept(tuple(map(Flow.model_validate, each)), due=now)
            for key, each in told["flows"].items()
        }
        made = {
            name: (commit, tuple(map(Part.model_validate, parts_)), Told.model_validate(about))
            for name, (commit, parts_, about) in told["made"].items()
        }
        self._kept, self._made = kept, made
        self._branches = {name: (now, branch) for name, branch in told["branches"].items()}

    def _read(
        self,
        wanted: Mapping[str, Callable[[], Any]],
        rest: Callable[[Any], float],
        *,
        patience: float = _PATIENCE,
    ) -> dict[str, Kept]:
        with self._lock:
            for key, work in wanted.items():
                kept = self._kept.setdefault(key, Kept())
                if kept.asking is None and self.clock() >= kept.due:
                    kept.asking = self._pool.submit(self._renew, kept, work, rest)
            awaited = []
            for key in wanted:
                kept = self._kept[key]
                if kept.asking and kept.value is None and not kept.problem:
                    awaited.append(kept.asking)
        if patience:
            wait(awaited, timeout=patience)
        return {key: self._kept[key] for key in wanted}

    def _renew(self, kept: Kept, work: Callable[[], Any], rest: Callable[[Any], float]) -> None:
        pause: float = _FAILED
        try:
            value = work()
            kept.value, kept.problem = value, ""
            kept.at = dt.datetime.now(dt.UTC).isoformat(timespec="milliseconds")
            pause = rest(value)
        except ForgeError as error:
            # The last answer stays, and says that it is old.
            kept.problem = str(error)
        except KeyError, ValueError, TypeError, IndexError:
            kept.problem = "GitHub's answer could not be read"
        finally:
            with self._lock:
                scarce = self._left < _RESERVE
                kept.due = self.clock() + (max(pause, _SCARCE) if scarce else pause)
                kept.asking = None

    def _activity(self, repository: str) -> Activity:
        base = f"repos/{repository}/actions"
        branch = self._branch(repository)

        def is_proposed(each: dict[str, Any]) -> bool:
            return _is_proposed(each, branch)

        runs = [
            each
            for each in self._get(f"{base}/runs?per_page=100")["workflow_runs"]
            if each["conclusion"] not in ("skipped", "stale")
            # Dependabot's own searches for updates; its pull requests have runs of their own.
            and not (each.get("path") or "").startswith("dynamic/dependabot/")
        ]
        live = [each for each in runs if each["status"] != "completed"]
        busy = {(each["workflow_id"], is_proposed(each)) for each in live}
        ended: dict[int, dict[str, Any]] = {}
        # Those of pull requests only where a workflow has no others, and those that
        # somebody broke off only where none came to an end.
        for each in sorted(
            runs, key=lambda each: (is_proposed(each), each["conclusion"] == "cancelled")
        ):
            workflow = each["workflow_id"]
            if each["status"] == "completed" and (workflow, is_proposed(each)) not in busy:
                ended.setdefault(workflow, each)
        found = []
        for each in (*live, *ended.values()):
            # Only these have something to add: how far it is, or whether it ran at all.
            looked = each["status"] != "completed" or each["conclusion"] == "failure"
            jobs = (
                self._get(f"{base}/runs/{each['id']}/jobs?per_page=100")["jobs"] if looked else None
            )
            found.append(
                _workflow(each, jobs, _usual(runs, each["workflow_id"]), is_proposed(each))
            )
        over = [each for each in runs if each["status"] == "completed"][:_PAST]
        passed: dict[str, str] = {}
        for each in runs:
            if each["conclusion"] == "success" and not is_proposed(each):
                passed.setdefault((each.get("path") or "").partition("@")[0], each["updated_at"])
        return Activity(workflows=tuple(found), past=tuple(map(_ended, over)), passed=passed)

    def _jobs(self, repository: str, run: int) -> tuple[dict[str, Any], ...]:
        """As GitHub tells them, since their steps are wanted one job at a time."""
        found: list[dict[str, Any]] = []
        for page in range(1, _PAGES + 1):
            path = f"repos/{repository}/actions/runs/{run}/jobs?per_page=100&page={page}"
            answer = self._get(path)
            found += answer["jobs"]
            if len(found) >= answer["total_count"] or not answer["jobs"]:
                break
        return tuple(found)

    def _plan(self, repository: str, run: int) -> Plan:
        told = self._get(f"repos/{repository}/actions/runs/{run}", keep=False)
        path, commit = told["path"].partition("@")[0], told["head_sha"]
        if not path.startswith(".github/"):
            # GitHub's own, such as for Pages, which has no file.
            return Plan(told["workflow_id"])
        # Those that are called, at the commit that the run took them from.
        taken = {
            each["path"]: each.get("sha") or "" for each in told.get("referenced_workflows") or ()
        }

        def text(place: str) -> str:
            owner, file, version = ci_plan.split(place)
            try:
                found = self._get(
                    f"repos/{owner or repository}/contents/{quote(file)}"
                    f"?ref={quote(taken.get(place) or version or commit, safe='')}",
                    keep=False,
                )
                return base64.b64decode(found["content"]).decode()
            except ForgeError, KeyError, ValueError, TypeError:
                # Of somebody who does not show it. The rest of the plan is worth having.
                return ""

        return Plan(told["workflow_id"], ci_plan.read(path, text))

    def _flows(self, repository: str) -> tuple[Flow, ...]:
        told = self.query(ci_files.QUERY, development.named(repository))["repository"]
        return ci_files.read(told["object"])

    def _offered(self, repository: str) -> dict[str, Any]:
        return self.query(ci_deploys.QUERY, development.named(repository))["repository"]

    def _usual(self, repository: str, workflow: int) -> dict[str, float]:
        """Seconds that each job has taken in the last runs that passed."""
        path = f"repos/{repository}/actions/workflows/{workflow}/runs?status=success"
        runs = self._get(f"{path}&per_page={_BEFORE}", keep=False)["workflow_runs"]
        return ci_jobs.usual(ci_jobs.read(self._jobs(repository, each["id"])) for each in runs)

    def _branch(self, repository: str) -> str:
        """Its default branch, which hardly ever changes."""
        at, name = self._branches.get(repository, (0.0, ""))
        if not name or self.clock() - at > _BRANCH:
            name = self._get(f"repos/{repository}", keep=False)["default_branch"]
            self._branches[repository] = (self.clock(), name)
        return name

    def _development(self, repository: str) -> Development:
        now = dt.datetime.now().astimezone()
        found = self.query(development.QUERY, development.asked(repository, now))["repository"]
        alerts = found["vulnerabilityAlerts"]
        while alerts and (page := alerts.get("pageInfo") or {}).get("hasNextPage"):
            asked = development.named(repository) | {"after": page["endCursor"]}
            further = self.query(development.ALERTS, asked)["repository"]["vulnerabilityAlerts"]
            alerts = further | {"nodes": [*alerts["nodes"], *further["nodes"]]}
        whole = found | {"vulnerabilityAlerts": alerts}
        return development.read(repository, whole, now, *self._made_of(repository, found))

    def _made_of(self, repository: str, found: dict[str, Any]) -> tuple[tuple[Part, ...], Told]:
        """Its parts and what it needs, which are looked for again only after a commit."""
        branch = (found["defaultBranchRef"] or {}).get("target") or {}
        commit = branch.get("oid", "")
        known, made, told = self._made.get(repository, ("", (), Told()))
        if not commit or commit == known:
            return made, told
        try:
            tree = self._get(f"repos/{repository}/git/trees/{commit}?recursive=1", keep=False)
            paths = [each["path"] for each in tree["tree"] if each["type"] == "blob"]
            there, telling = parts.places(paths), relations.files(paths)
            made_now = (
                parts.read(there, self._asked(repository, parts.question(there))) if there else ()
            )
            told_now = (
                relations.read(telling, self._asked(repository, relations.question(telling)))
                if telling
                else Told()
            )
        except ForgeError:
            # The earlier ones stay, and the rest of the answer is worth having.
            return made, told
        self._made[repository] = (commit, made_now, told_now)
        return made_now, told_now

    def _asked(self, repository: str, question: tuple[str, dict[str, str]]) -> dict[str, Any]:
        text, variables = question
        return self.query(text, development.named(repository) | variables)["repository"]

    def _owned(self, owner: str) -> tuple[str, ...]:
        since = (dt.datetime.now(dt.UTC) - _RECENT).isoformat()
        query = f"search/repositories?q=user:{owner}+archived:false&sort=updated&per_page=100"
        return tuple(
            each["full_name"] for each in self._get(query)["items"] if each["pushed_at"] >= since
        )

    def _icon(self, repository: str) -> bytes:
        # Neither answer is kept beside the icon: a list of all files is long.
        tree = self._get(f"repos/{repository}/git/trees/HEAD?recursive=1", keep=False)["tree"]
        files = {each["path"]: each for each in tree if each["type"] == "blob"}
        path = best((name, each["size"]) for name, each in files.items())
        if path is None:
            return b""
        blob = self._get(f"repos/{repository}/git/blobs/{files[path]['sha']}", keep=False)
        picture = base64.b64decode(blob["content"])
        return picture if picture.startswith(PNG) else b""

    def _get(self, path: str, *, keep: bool = True) -> Any:
        tag, known = self._tags.get(path, ("", None))
        answer = self.ask(path, tag)
        if answer.left is not None:
            self._left = answer.left
        if answer.status == 304:
            return known
        if answer.status != 200:
            raise ForgeError(f"GitHub answered {answer.status}")
        value = json.loads(answer.body)
        if not keep:
            return value
        with self._lock:
            # Runs come and go, and their jobs with them.
            if len(self._tags) > 1000:
                self._tags.clear()
            self._tags[path] = (answer.tag, value)
        return value


def _with_files(
    activity: Activity, flows: tuple[Flow, ...] | None, why: Mapping[int, tuple[Fault, ...]]
) -> Activity:
    """Each run with what its file says of it, and why it failed.

    One without a file here is known by its path."""
    known = {each.path: each.delivers for each in flows or ()}
    runs = activity.workflows and tuple(
        each.model_copy(
            update={
                "delivers": None if flows is None else known.get(each.path, "pages" in each.path),
                "faults": why.get(each.id, ()),
            }
        )
        for each in activity.workflows
    )
    return activity.model_copy(update={"workflows": runs, "flows": flows})


def _workflow(
    run: dict[str, Any], jobs: list[dict[str, Any]] | None, usual: float | None, proposed: bool
) -> Workflow:
    steps = [step for job in jobs or () for step in job.get("steps") or ()]
    over = run["status"] == "completed"
    if over:
        state = _CONCLUSIONS.get(run["conclusion"], "cancelled")
        if state == "failed" and jobs is not None and not steps:
            state = "unstarted"
    else:
        state = "running" if run["status"] == "in_progress" else "queued"
    return Workflow(
        id=run["id"],
        name=run["name"] or "Workflow",
        title=run["display_title"] or "",
        branch=run["head_branch"] or "",
        url=run["html_url"],
        proposed=proposed,
        state=state,
        started=run["run_started_at"],
        finished=run["updated_at"] if over else None,
        done=sum(step["status"] == "completed" for step in steps),
        total=len(steps),
        now=next((step["name"] for step in steps if step["status"] == "in_progress"), ""),
        usual=usual,
        commit=run.get("head_sha") or "",
        event=run.get("event") or "",
        path=(run.get("path") or "").partition("@")[0],
    )


def _let_go(kept: Kept) -> None:
    kept.due = 0


def _pull_key(repository: str, branch: str) -> str:
    return f"{repository} pull {branch}"


def _rest_of(found: Found) -> float:
    pull = found.pull
    if pull is None:
        return _IDLE
    if pull.state in ("merged", "closed"):
        return _OVER
    # Whether it can be merged, GitHub works out only when it is asked, and says so the next time.
    return _BUSY if pull.checks == "running" or pull.way == "unknown" else _IDLE


def _is_open(job: Job) -> bool:
    return job.state in ("waiting", "queued", "running")


def _is_proposed(run: dict[str, Any], default: str) -> bool:
    """Whether it is about a change, and not the default branch or a version made from it."""
    if run["event"] in ("pull_request", "pull_request_target") or run.get("pull_requests"):
        return True
    branch = run["head_branch"]
    is_own = branch in (None, default) or run["event"] in ("schedule", "release")
    return not is_own and not _VERSION.match(branch)


def _ended(run: dict[str, Any]) -> Ended:
    return Ended(
        id=run["id"],
        state=_CONCLUSIONS.get(run["conclusion"], "cancelled"),
        started=run["run_started_at"],
        seconds=_seconds(run),
    )


def _usual(runs: list[dict[str, Any]], workflow: int) -> float | None:
    taken = [
        _seconds(each)
        for each in runs
        if each["workflow_id"] == workflow and each["conclusion"] == "success"
    ]
    return statistics.median(taken) if taken else None


def _seconds(run: dict[str, Any]) -> float:
    return (_time(run["updated_at"]) - _time(run["run_started_at"])).total_seconds()


def _time(text: str) -> dt.datetime:
    return dt.datetime.fromisoformat(text)
