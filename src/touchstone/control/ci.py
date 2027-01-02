"""Which machines run the CI of which repository, and how much of it at once.

All of it is written in one repository of the owner, and stays there: what is changed from the
app becomes a pull request in it, and is brought to GitHub and the machines by the commands that
`machines.toml` names. Nothing is changed beside it, so it always says what is so.
"""

import fnmatch
import json
import re
import shutil
import threading
import time
from collections.abc import Mapping, Sequence
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from typing import Annotated, Any, Literal

import yaml
from pydantic import Field, StringConstraints

from touchstone.command import environment, run
from touchstone.config import ConfigError
from touchstone.control.jobs import Job, Jobs
from touchstone.control.settings import Ci
from touchstone.machine import states_directory
from touchstone.records import Record

#: Seconds for which each is taken as it was: the files and variables, and who is at work.
_FILES, _RUNNERS = 600, 90
_PATIENCE = 120
_GITHUB = "https://github.com/"
#: What GitHub gives every runner on a Mac by itself, as far as it is asked for.
_MAC = ("self-hosted", "macOS")
#: Pools that a scope may have beside its usual one.
_SIZES = ("large", "medium", "medium_main", "control")


class Route(Record):
    """Where the jobs of one repository run that ask for `name`. No value: with GitHub."""

    repository: Annotated[str, StringConstraints(pattern=r"^[\w.-]+/[\w.-]+$")]
    name: Annotated[str, StringConstraints(pattern=r"^[A-Z][A-Z0-9_]{0,80}$")]
    value: Annotated[str, StringConstraints(pattern=r"^[\w.\-\[\]\", ]{1,200}$")] | None = None


class Pool(Record):
    host: Annotated[str, StringConstraints(pattern=r"^[\w.-]+$")]
    scope: Annotated[str, StringConstraints(pattern=r"^[\w.-]+$")]
    field: Literal["min", "max", "priority"]
    value: Annotated[int, Field(ge=0, le=100)]


class Change(Record):
    routes: Annotated[tuple[Route, ...], Field(max_length=50)] = ()
    pools: Annotated[tuple[Pool, ...], Field(max_length=50)] = ()


class Runners:
    """The CI of the owner, as its repository, GitHub and the runners say it is."""

    def __init__(self, settings: Ci, jobs: Jobs) -> None:
        self._settings, self._jobs = settings, jobs
        self._folder = states_directory() / "ci" / settings.repository.replace("/", "--")
        #: The clone is ours alone, and one thing at a time is done in it.
        self._clone = threading.Lock()
        self._lock = threading.Lock()
        self._asked: dict[str, float] = {}
        self._files: dict[str, Any] = {"routes": {}, "monitored": [], "hosts": {}}
        self._live: dict[str, dict[str, str] | None] = {}
        self._runners: dict[str, list[dict[str, Any]]] = {}
        self._problem, self._at = "", ""
        self._pool = ThreadPoolExecutor(max_workers=6, thread_name_prefix="ci")

    def remember(self) -> Any:
        return {"files": self._files, "live": self._live, "runners": self._runners}

    def restore(self, told: Any) -> None:
        self._files, self._live, self._runners = told["files"], told["live"], told["runners"]

    def told(self) -> dict[str, Any]:
        self._when_old("files", _FILES, self.read)
        if self._files["hosts"]:
            self._when_old("runners", _RUNNERS, self.look)
        files = self._files
        return {
            "repository": self._settings.repository,
            "problem": self._problem,
            "is_known": bool(files["hosts"]),
            "can_change": {
                "routes": bool(self._settings.apply_routes),
                "pools": bool(self._settings.apply_pools),
            },
            "repositories": [
                self._repository(name, wanted) for name, wanted in files["routes"].items()
            ],
            "hosts": [self._host(name, host) for name, host in files["hosts"].items()],
        }

    def read(self) -> None:
        """The files as they are on GitHub now, and what the repositories really have."""
        with self._clone:
            self._fetch()
            files = self._read(self._folder)
        self._files = files
        names = list(files["routes"])
        prefixes = {
            each.rpartition("_")[0] for wanted in files["routes"].values() for each in wanted
        }
        mark = min(prefixes, key=len, default="")
        for name, found in zip(names, self._pool_map(self._variables, names), strict=True):
            self._live[name] = (
                None if found is None else {k: v for k, v in found.items() if k.startswith(mark)}
            )

    def look(self) -> None:
        scopes = {_scope(each) for host in self._files["hosts"].values() for each in host["scopes"]}
        for scope, found in zip(scopes, self._pool_map(_runners, scopes), strict=True):
            if found is not None:
                self._runners[scope] = found

    def change(self, wish: Change) -> Job:
        if not wish.routes and not wish.pools:
            raise ConfigError("nothing is changed")
        if wish.routes and not self._settings.apply_routes:
            raise ConfigError("machines.toml names no command that applies routes")
        if wish.pools and not self._settings.apply_pools:
            raise ConfigError("machines.toml names no command that applies pools")
        job = self._jobs.begin(
            Job("ci", _title(wish), "ci"), lambda job: self._carry_out(job, wish)
        )
        if job is None:
            raise ConfigError("a change of the CI is under way already")
        return job

    def _carry_out(self, job: Job, wish: Change) -> bool:
        with self._clone:
            self._fetch()
            self._write(wish)
            job.detail, job.share = "Checking", 0.2
            for command in self._settings.check:
                if not job.run(command, cwd=self._folder, env=_env()):
                    return False
            if not self._git("status", "--porcelain"):
                job.detail = "it is so already"
                return True
            job.detail, job.share = "Pull request", 0.4
            number = self._propose(wish)
            job.detail, job.share = f"Merging #{number}", 0.6
            merge = ["gh", "pr", "merge", number, "--squash", "--delete-branch"]
            if not job.run([*merge, "--repo", self._settings.repository], env=_env()):
                # It stays open, and nothing was brought anywhere.
                job.detail = f"#{number} is open and was not merged: {(job.lines or ['?'])[-1]}"
                return False
            self._fetch()
            job.detail, job.share = "Applying", 0.8
            for command in self._commands(wish):
                if not job.run(command, cwd=self._folder, env=_env()):
                    return False
        self._asked.clear()
        job.detail = ""
        return True

    def _write(self, wish: Change) -> None:
        wanted, paths = self._read(self._folder), {}
        for each in wish.routes:
            path = self._folder / self._settings.routes
            paths[path] = _written(
                paths.get(path) or path.read_text(encoding="utf-8"),
                *("routes", each.repository, each.name),
                _quoted(each.value) if each.value else None,
            )
            mine = wanted["routes"].setdefault(each.repository, {})
            mine.pop(each.name, None)
            if each.value:
                mine[each.name] = each.value
            elif not mine:
                raise ConfigError("this is the last route of it; take the repository out by hand")
        for each in wish.pools:
            host = wanted["hosts"].get(each.host)
            scope = next(
                (s for s in (host or {}).get("scopes", ()) if s["name"] == each.scope), None
            )
            if scope is None or not _is_allowed(each.host, self._settings.hosts):
                raise ConfigError("this pool is not changed from here")
            path = next(
                path
                for path in self._folder.glob(self._settings.pools)
                if path.parent.name == each.host
            )
            paths[path] = _written(
                paths.get(path) or path.read_text(encoding="utf-8"),
                *("scopes", each.scope, each.field, str(each.value)),
            )
            scope[each.field] = each.value
        for path, text in paths.items():
            path.write_text(text, encoding="utf-8")
        if self._read(self._folder) != wanted:
            raise ConfigError("the file is written in a way that cannot be changed from here")

    def _commands(self, wish: Change) -> list[list[str]]:
        routed = dict.fromkeys(each.repository for each in wish.routes)
        pooled = dict.fromkeys((each.host, each.scope) for each in wish.pools)
        return [
            [word.replace("{repository}", name) for word in self._settings.apply_routes]
            for name in routed
        ] + [
            [
                word.replace("{host}", host).replace("{scope}", scope)
                for word in self._settings.apply_pools
            ]
            for host, scope in pooled
        ]

    def _propose(self, wish: Change) -> str:
        branch = f"chore/ci-{time.strftime('%m%d-%H%M%S')}"
        title = f"chore(ci): {_title(wish)}"[:72]
        self._git("checkout", "--quiet", "-b", branch)
        self._git("commit", "--quiet", "--all", "--message", title)
        self._git("push", "--quiet", "origin", branch)
        body = "Changed from the Touchstone app.\n\n" + "\n".join(
            f"- {each}" for each in _said(wish)
        )
        made = _gh(
            *("pr", "create", "--repo", self._settings.repository, "--head", branch),
            *("--title", title, "--body", body),
        )
        number = made.strip().rpartition("/")[2]
        if not number.isdecimal():
            raise ConfigError("GitHub did not say which pull request it made")
        return number

    def _fetch(self) -> None:
        if not (self._folder / ".git").is_dir():
            shutil.rmtree(self._folder, ignore_errors=True)
            self._folder.parent.mkdir(parents=True, exist_ok=True)
            _gh("repo", "clone", self._settings.repository, str(self._folder))
        self._git("fetch", "--quiet", "--prune", "origin")
        self._git("checkout", "--quiet", "--force", "--detach", "origin/HEAD")
        self._git("clean", "--quiet", "-fd")

    def _git(self, *words: str) -> str:
        told = run(["git", *words], cwd=self._folder, timeout=_PATIENCE, env=_env())
        if not told.ok:
            raise ConfigError(f"git {words[0]}: {told.tail(200)}")
        return told.stdout.strip()

    def _read(self, folder: Path) -> dict[str, Any]:
        try:
            table = yaml.safe_load((folder / self._settings.routes).read_text(encoding="utf-8"))
            hosts = {
                path.parent.name: yaml.safe_load(path.read_text(encoding="utf-8"))
                for path in sorted(folder.glob(self._settings.pools))
            }
            # Looked at here, so that nothing later has to ask whether it is there.
            routes = {
                str(k): {str(a): str(b) for a, b in v.items()} for k, v in table["routes"].items()
            }
            for host in hosts.values():
                assert all(each["name"] and each["url"] for each in host["scopes"])
        except (
            OSError,
            yaml.YAMLError,
            KeyError,
            TypeError,
            AttributeError,
            AssertionError,
        ) as error:
            raise ConfigError(f"the CI files cannot be read ({type(error).__name__})") from None
        return {"routes": routes, "monitored": table.get("monitored") or [], "hosts": hosts}

    def _repository(self, name: str, wanted: Mapping[str, str]) -> dict[str, Any]:
        live = self._live.get(name)
        names = [*wanted, *(each for each in live or () if each not in wanted)]
        return {
            "repository": name,
            # Something else moves these for a while, when a pool is full.
            "is_monitored": name in self._files["monitored"],
            "options": self._options(name),
            "routes": [
                {
                    "name": each,
                    "value": wanted.get(each),
                    "live": None if live is None else live.get(each),
                    "is_known": live is not None,
                }
                for each in names
            ],
        }

    def _options(self, repository: str) -> list[dict[str, str]]:
        """What serves it: an enabled scope of its own or of its owner."""
        found = {}
        for name, host in self._files["hosts"].items():
            for scope in host["scopes"]:
                if not scope.get("enabled", True):
                    continue
                if _scope(scope).lower() not in (
                    repository.lower(),
                    repository.split("/")[0].lower(),
                ):
                    continue
                for label in _labels(host, scope):
                    found.setdefault(label, {"value": label, "host": name})
        return list(found.values())

    def _host(self, name: str, host: Mapping[str, Any]) -> dict[str, Any]:
        pools = []
        for scope in host["scopes"]:
            runners = self._runners.get(_scope(scope))
            for kind in ("", *(each for each in _SIZES if scope.get(each))):
                labels = _labels(host, scope, kind)
                own = [each for each in runners or () if _serves(each, labels, host)]
                pools.append(
                    {
                        "scope": scope["name"],
                        "target": _scope(scope),
                        "kind": kind,
                        "label": labels[0],
                        "is_on": bool(scope.get("enabled", True)),
                        "min": scope.get("min", 0) if not kind else 0,
                        "max": _most(host, scope, kind),
                        "priority": scope.get(f"{kind}_priority" if kind else "priority", 0),
                        "online": None if runners is None else len(own),
                        "busy": None if runners is None else sum(each["busy"] for each in own),
                        # Only what is rendered from these numbers can be set by them.
                        "can_change": bool(self._settings.apply_pools)
                        and not kind
                        and _is_allowed(name, self._settings.hosts),
                    }
                )
        return {
            "host": name,
            "kind": "linux" if "label" in host else "mac",
            "slots": host.get("slots"),
            "pools": pools,
        }

    def _variables(self, repository: str) -> dict[str, str] | None:
        try:
            told = _gh("api", f"repos/{repository}/actions/variables?per_page=30")
            return {each["name"]: each["value"] for each in json.loads(told)["variables"]}
        except ConfigError, ValueError, KeyError:
            return None

    def _pool_map(self, work: Any, given: Any) -> Any:
        with ThreadPoolExecutor(8) as pool:
            return list(pool.map(work, given))

    def _when_old(self, what: str, fresh: float, work: Any) -> None:
        with self._lock:
            if time.monotonic() - self._asked.get(what, float("-inf")) < fresh:
                return
            self._asked[what] = time.monotonic()

        def ask() -> None:
            try:
                work()
                self._problem = ""
            except ConfigError as error:
                self._problem = str(error)

        self._pool.submit(ask)


def _runners(scope: str) -> list[dict[str, Any]] | None:
    kind = "repos" if "/" in scope else "orgs"
    try:
        told = json.loads(_gh("api", f"{kind}/{scope}/actions/runners?per_page=100"))
        return [
            {
                "name": each["name"],
                "busy": each["busy"],
                "labels": [label["name"] for label in each["labels"]],
            }
            for each in told["runners"]
            if each["status"] == "online"
        ]
    except ConfigError, ValueError, KeyError:
        return None


def _serves(runner: Mapping[str, Any], labels: Sequence[str], host: Mapping[str, Any]) -> bool:
    if "label" not in host:
        return runner["name"] == host.get("name")
    # The runner of a pod carries no label, but the name of its pool.
    return re.fullmatch(re.escape(labels[0]) + r"-runner-[a-z0-9]+", runner["name"]) is not None


def _labels(
    host: Mapping[str, Any], scope: Mapping[str, Any], kind: str | None = None
) -> list[str]:
    """What a workflow can ask for. Of one pool, or of all that a scope has."""
    if "label" not in host:
        asked = [[*_MAC], *([*_MAC, each] for each in host.get("labels") or ())]
        return [json.dumps(each, separators=(",", ":")) for each in asked]
    usual = str(scope.get("label", host["label"]))
    if kind:
        return [str(host[kind]["label"])]
    if kind == "":
        return [usual]
    return [usual, *(str(host[each]["label"]) for each in _SIZES if scope.get(each))]


def _most(host: Mapping[str, Any], scope: Mapping[str, Any], kind: str) -> int | None:
    if "label" not in host:
        return 1
    return (
        scope.get(f"{kind}_max", host[kind].get("max"))
        if kind
        else scope.get("max", host.get("max"))
    )


def _is_allowed(host: str, patterns: Sequence[str]) -> bool:
    return any(fnmatch.fnmatch(host, each) for each in patterns)


def _scope(scope: Mapping[str, Any]) -> str:
    return str(scope["url"]).removeprefix(_GITHUB).strip("/")


def _title(wish: Change) -> str:
    said = _said(wish)
    return said[0] if len(said) == 1 else f"change {len(said)} settings of the runners"


def _said(wish: Change) -> list[str]:
    return [
        f"run {each.repository.partition('/')[2]} on {each.value or 'GitHub'}"
        for each in wish.routes
    ] + [f"set {each.field} of {each.scope} to {each.value}" for each in wish.pools]


def _written(text: str, heading: str, item: str, key: str, value: str | None) -> str:
    """One `key` under one `item` of a file, changed as a line.

    What the owner wrote around it stays. Whoever calls this reads the result again and compares.
    """
    lines = text.splitlines(keepends=True)
    start = next((n for n, each in enumerate(lines) if each.startswith(f"{heading}:")), None)
    if start is None:
        raise ConfigError(f"there is no {heading} in this file")
    begins = re.compile(rf"  (?:- name: )?{re.escape(item)}:?\s*(?:#.*)?$")
    at = next((n for n in range(start + 1, len(lines)) if begins.match(lines[n])), None)
    if at is None:
        if value is None or heading != "routes":
            raise ConfigError(f"there is no {item} in this file")
        last = len(text.rstrip().splitlines())
        return "".join([*lines[:last], f"  {item}:\n    {key}: {value}\n", *lines[last:]])
    end = at + 1
    while end < len(lines) and (not lines[end].strip() or lines[end].startswith("    ")):
        end += 1
    there = next((n for n in range(at, end) if lines[n].startswith(f"    {key}:")), None)
    fresh = [] if value is None else [f"    {key}: {value}\n"]
    if there is None:
        return "".join([*lines[: at + 1], *fresh, *lines[at + 1 :]])
    return "".join([*lines[:there], *fresh, *lines[there + 1 :]])


def _quoted(value: str) -> str:
    return value if re.fullmatch(r"[A-Za-z][\w.-]*", value) else f"'{value}'"


def _env() -> dict[str, str]:
    return environment("SSH_AUTH_SOCK") | {"GIT_TERMINAL_PROMPT": "0"}


def _gh(*words: str) -> str:
    told = run(["gh", *words], cwd=Path.home(), timeout=_PATIENCE, env=_env())
    if not told.ok:
        raise ConfigError(f"GitHub: {told.tail(200)}")
    return told.stdout
