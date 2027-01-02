"""Where each project runs: which version since when, and whether it answers.

Three sources say it. GitHub keeps the deployments of a repository, the machines know their
containers, and Cloudflare its Workers. Whether an address answers is asked from here, as a
visitor would.
"""

import datetime as dt
import socket
import ssl
import threading
import time
import urllib.error
import urllib.request
from collections.abc import Callable, Iterable, Mapping
from concurrent.futures import ThreadPoolExecutor
from typing import Any, Literal
from urllib.parse import urlsplit

from touchstone.cloudflare import Worker, stage
from touchstone.control.machines import Container, State
from touchstone.control.settings import Production
from touchstone.records import Record
from touchstone.search import is_website

Health = Literal["up", "slow", "down", "unknown"]
#: Seconds that an answer counts, and how long one is waited for.
_FRESH, _PATIENCE = 180, 8
#: Milliseconds from which an answer is called slow.
_SLOW = 2_000
#: Who runs it, by who made the deployment or where its address lies.
_MAKERS = {"vercel": "vercel", "cloudflare-pages": "cloudflare", "netlify": "netlify"}
_HOSTS = {
    ".vercel.app": "vercel",
    ".pages.dev": "cloudflare",
    ".workers.dev": "cloudflare",
    ".github.io": "github",
    ".netlify.app": "netlify",
}


class Deployed(Record):
    """One project in one environment."""

    repository: str
    environment: str
    #: Which of several that one repository makes. Empty: the repository as a whole.
    service: str = ""
    #: The id of one of the owner's machines. Empty: `host` says more.
    machine: str = ""
    #: `vercel`, `cloudflare`, `github`, `pypi` and so on. Empty: nobody says.
    host: str = ""
    url: str = ""
    #: As it calls itself. Empty: only its commit is known.
    version: str = ""
    commit: str = ""
    at: str
    state: Literal["live", "failed", "deploying", "stopped"]
    health: Health = "unknown"
    #: How long it took to answer, and when that was asked.
    milliseconds: int | None = None
    asked: str | None = None
    #: Why it does not answer: `dns`, `tls`, `timeout`, `refused`, or the number that HTTP gave.
    fault: str = ""
    #: What the last deployment left behind.
    log: str = ""
    #: The services of it on that machine, and how many of them run well.
    services: tuple[Container, ...] = ()


class Answer(Record):
    """What an address said. The same fields are in `Deployed`."""

    health: Health = "unknown"
    milliseconds: int | None = None
    asked: str | None = None
    fault: str = ""


class Answers:
    """Whether addresses answer. What is known is told at once, and asked again meanwhile."""

    def __init__(self, ask: Callable[[str, bool], Answer] | None = None) -> None:
        self._ask = ask or visit
        self._known: dict[str, Answer] = {}
        self._asked: dict[str, float] = {}
        self._lock = threading.Lock()
        self._pool = ThreadPoolExecutor(max_workers=6, thread_name_prefix="visits")

    def remember(self) -> Any:
        return {url: answer.model_dump() for url, answer in self._known.copy().items()}

    def restore(self, told: Any) -> None:
        self._known = {url: Answer.model_validate(answer) for url, answer in told.items()}

    def of(self, url: str, *, is_page: bool = True) -> Answer:
        """Without `is_page`, it need not have anything at that address, only answer."""
        if urlsplit(url).scheme != "https":
            return Answer()
        with self._lock:
            if time.monotonic() - self._asked.get(url, float("-inf")) > _FRESH:
                self._asked[url] = time.monotonic()
                self._pool.submit(self._visit, url, is_page)
        return self._known.get(url, Answer())

    def _visit(self, url: str, is_page: bool) -> None:
        now = dt.datetime.now(dt.UTC).isoformat(timespec="seconds")
        self._known[url] = self._ask(url, is_page).model_copy(update={"asked": now})


class _Stay(urllib.request.HTTPRedirectHandler):
    """An answer that leads elsewhere is an answer, and nobody is sent after it."""

    def redirect_request(self, *_: Any) -> None:
        return None


def visit(url: str, is_page: bool = True) -> Answer:
    began = time.monotonic()
    try:
        asked = urllib.request.Request(url, headers={"User-Agent": "touchstone"})
        with urllib.request.build_opener(_Stay).open(asked, timeout=_PATIENCE):
            pass
    except urllib.error.HTTPError as error:
        # A login page that stands before it says nothing of what is behind.
        ahead = error.headers.get("Location", "")
        if "cloudflareaccess.com" in ahead or "/cdn-cgi/" in ahead:
            return Answer()
        # One that wants a login itself, or leads to another page, is there.
        if error.code >= 500 or (is_page and error.code in (404, 410)):
            return Answer(health="down", fault=str(error.code))
    except (OSError, ValueError) as error:
        return Answer(health="down", fault=_fault(error))
    took = round((time.monotonic() - began) * 1000)
    return Answer(health="slow" if took > _SLOW else "up", milliseconds=took)


def _fault(error: Exception) -> str:
    # What went wrong on the way there is wrapped once more.
    match getattr(error, "reason", error):
        case ssl.SSLError():
            return "tls"
        case socket.gaierror():
            return "dns"
        case TimeoutError():
            return "timeout"
        case ConnectionError():
            return "refused"
    return "other"


def everywhere(
    repositories: Iterable[Mapping[str, Any]],
    machines: Iterable[State],
    answers: Answers,
    production: Mapping[str, Production] | None = None,
    workers: Mapping[str, tuple[Worker, ...]] | None = None,
) -> list[Deployed]:
    """`repositories` as the app gets them. Those that run nowhere are not in it."""
    machines, found = list(machines), []
    for each in repositories:
        known = (production or {}).get(each["repository"], Production())
        told = list(_by_github(each, answers, known, {machine.id for machine in machines}))
        seen = list(_by_machines(each["repository"], machines, known.containers))
        main = next((one for one in told if _is_main(one.environment)), None)
        if main and len(seen) == 1:
            # Both tell of the same. What was seen to run counts more than what was reported.
            told[told.index(main)] = _joined(main, seen.pop(), each)
        own = (workers or {}).get(each["repository"], ())
        here = _with_workers(each["repository"], told, own, answers) + seen
        found += here + [one for one in _by_homepage(each, answers, known) if _is_new(one, here)]
    return found


def _is_new(one: Deployed, here: list[Deployed]) -> bool:
    """Nothing else tells of what people use, or of that address."""
    there = urlsplit(one.url).hostname
    return not any(
        _is_main(each.environment) or urlsplit(each.url).hostname == there for each in here
    )


def _by_homepage(
    place: Mapping[str, Any], answers: Answers, known: Production
) -> Iterable[Deployed]:
    """A host that takes each push by itself may tell GitHub nothing. Its address is known."""
    development = place.get("development") or {}
    url = known.url or development.get("homepage") or ""
    commits = development.get("commits") or ()
    if not is_website(url) or not commits:
        return
    yield Deployed(
        repository=place["repository"],
        environment="production",
        host=known.host or _host("production", "", url),
        url=url,
        at=commits[0]["at"],
        state="live",
        **dict(answers.of(url)),
    )


def _with_workers(
    repository: str, told: list[Deployed], workers: tuple[Worker, ...], answers: Answers
) -> list[Deployed]:
    there, short = list(told), repository.partition("/")[2].lower()
    for worker in workers:
        at = next((each for each in there if urlsplit(each.url).hostname in worker.domains), None)
        # GitHub names the one that answers at that address already, with its version.
        at = at or next(
            (each for each in told if worker.name == short and _is_main(each.environment)), None
        )
        if at:
            there[there.index(at)] = at.model_copy(
                update={"host": "cloudflare", "service": worker.name}
            )
        else:
            there.append(_by_cloudflare(repository, worker, answers))
    return there


def _by_cloudflare(repository: str, worker: Worker, answers: Answers) -> Deployed:
    url = f"https://{worker.domains[0]}" if worker.domains else ""
    # Many serve only other programs, and say at their own address that nothing is there.
    answer = answers.of(url, is_page=False)
    return Deployed(
        repository=repository,
        environment=stage(worker.name),
        service=worker.name,
        host="cloudflare",
        url=url,
        at=worker.at,
        state="live",
        **dict(answer),
    )


def _is_main(environment: str) -> bool:
    return environment.lower() in ("production", "prod")


def _joined(told: Deployed, seen: Deployed, place: Mapping[str, Any]) -> Deployed:
    known = (place.get("development") or {}).get("deployments") or ()
    versions = {each["commit"]: each["version"] for each in known}
    ill = "down" in (told.health, seen.health)
    return told.model_copy(
        update={
            "machine": seen.machine,
            "services": seen.services,
            "at": seen.at,
            "commit": seen.commit or told.commit,
            "version": versions.get(seen.commit, "") if seen.commit else told.version,
            "state": told.state if seen.state == "live" else seen.state,
            "health": "down" if ill else told.health if told.health != "unknown" else seen.health,
        }
    )


def _by_github(
    place: Mapping[str, Any], answers: Answers, known: Production, ids: set[str]
) -> Iterable[Deployed]:
    development = place.get("development") or {}
    newest: dict[str, list[dict[str, Any]]] = {}
    for each in development.get("deployments") or ():
        newest.setdefault(each["environment"], []).append(each)
    for name, all_ in newest.items():
        # A preview belongs to a pull request and not to what people use.
        # What goes to a store is followed there, build by build.
        if name.lower().startswith(("preview", "store", "app-store")):
            continue
        latest = all_[0]
        # What runs is the last one that went well, whatever came of the attempts since.
        live = next((each for each in all_ if each["state"] == "live"), latest)
        is_main = _is_main(name)
        url = live["url"]
        if is_main:
            # The address of one deployment alone stays with that one, and often wants a login.
            url = known.url or development.get("homepage") or url
        host = (known.host if is_main else "") or _host(name, live["by"], url)
        if not (is_main or url or host):
            # Only a name that secrets or approvals are kept under. Nothing runs there.
            continue
        yield Deployed(
            repository=place["repository"],
            environment=name,
            machine=known.host if is_main and known.host in ids else "",
            host=host,
            url=url,
            version=live["version"],
            commit=live["commit"],
            at=live["at"],
            state=latest["state"],
            **dict(answers.of(url)),
            log=latest["log"],
        )


def _host(environment: str, by: str, url: str) -> str:
    if environment in ("github-pages", "pypi", "testflight", "npm"):
        return environment.removesuffix("-pages")
    if made := _MAKERS.get(by.removesuffix("[bot]")):
        return made
    there = urlsplit(url).hostname or ""
    return next((host for end, host in _HOSTS.items() if there.endswith(end)), "")


def _by_machines(repository: str, machines: list[State], project: str = "") -> Iterable[Deployed]:
    name = repository.partition("/")[2].lower()
    for machine in machines:
        own = [
            each
            for each in machine.containers
            if _belongs(each, repository.lower(), (name, project))
        ]
        running = [each for each in own if each.is_running]
        # A container of before is kept for going back to, and is no fault.
        if not own or not (shown := running or own):
            continue
        # The program itself rather than its database, whose image may be named after it as well.
        main = min(shown, key=lambda each: _rank(_called(each.image), name))
        ill = any(each.health == "unhealthy" for each in running)
        well = any(each.health == "healthy" for each in running)
        yield Deployed(
            repository=repository,
            environment="containers",
            machine=machine.id,
            version=_tag(main.image),
            commit=main.revision,
            at=main.started or machine.read or "",
            state="live" if running else "stopped",
            health="down" if ill or not running else "up" if well else "unknown",
            services=tuple(shown),
        )


def _belongs(each: Container, repository: str, names: tuple[str, ...]) -> bool:
    source = each.source.lower().removesuffix(".git")
    is_called = bool(each.project) and each.project.lower() in names
    return source.endswith(f"github.com/{repository}") or is_called


def _rank(image: str, name: str) -> int:
    if image == name:
        return 0
    if not image.startswith(name):
        return 3
    return 2 if image.endswith(("-db", "-proxy", "-cache")) else 1


def _called(image: str) -> str:
    return image.partition("@")[0].rpartition("/")[2].partition(":")[0].lower()


def _tag(image: str) -> str:
    tag = image.partition("@")[0].rpartition("/")[2].partition(":")[2]
    return "" if tag in ("latest", "local", "dev") else tag
