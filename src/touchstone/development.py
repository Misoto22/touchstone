"""How a repository comes along: its version, its changes, its packages and what is planned."""

import datetime as dt
import re
from collections.abc import Iterator
from itertools import islice, pairwise
from typing import Any, Literal

from pydantic import Field

from touchstone.parts import Part, with_holes
from touchstone.records import Record
from touchstone.relations import Told

#: Weeks of commits that are counted, the one that goes on included.
WEEKS = 12
#: So many open pull requests are read. With fewer, one that is missing is not open.
OPEN = 50
#: And so many that are over, for whoever still works on the branch of one.
_OVER = 50
_ALERTS = """
      pageInfo { hasNextPage endCursor }
      nodes {
        number vulnerableManifestPath
        securityVulnerability {
          severity package { ecosystem name } firstPatchedVersion { identifier }
        }
      }
"""
#: The alerts after those that `QUERY` brings.
ALERTS = (
    """query($owner: String!, $name: String!, $after: String!) {
  repository(owner: $owner, name: $name) {
    vulnerabilityAlerts(states: OPEN, first: 100, after: $after) {"""
    + _ALERTS
    + "} } }"
)
_COUNTS = "".join(f" w{week}: history(since: $w{week}) {{ totalCount }}" for week in range(WEEKS))
QUERY = (
    "query($owner: String!, $name: String!"
    + "".join(f", $w{week}: GitTimestamp!" for week in range(WEEKS))
    + """) {
  repository(owner: $owner, name: $name) {
    description homepageUrl isPrivate hasVulnerabilityAlertsEnabled primaryLanguage { name }
    latestRelease {
      tagName publishedAt url description tag { compare(headRef: "HEAD") { aheadBy } }
    }
    releases(first: 6, orderBy: {field: CREATED_AT, direction: DESC}) {
      nodes { tagName publishedAt url description isDraft isPrerelease tagCommit { oid } }
    }
    deployments(first: 30, orderBy: {field: CREATED_AT, direction: DESC}) {
      nodes {
        environment createdAt creator { login } commit { oid }
        latestStatus { state environmentUrl logUrl }
      }
    }
    defaultBranchRef { target { ... on Commit {
      oid history(first: 20) { nodes { message committedDate url } }
      """
    + _COUNTS
    + """
    } } }
    open: pullRequests(
      states: OPEN, first: """
    + str(OPEN)
    + """, orderBy: {field: UPDATED_AT, direction: DESC}
    ) {
      nodes {
        number title url isDraft updatedAt headRefName isCrossRepository
        author { __typename login }
        commits(last: 1) { nodes { commit { statusCheckRollup { state } } } }
      }
    }
    over: pullRequests(
      states: [MERGED, CLOSED], first: """
    + str(_OVER)
    + """, orderBy: {field: UPDATED_AT, direction: DESC}
    ) { nodes { number title url state headRefName isCrossRepository } }
    openIssues: issues(
      states: OPEN, first: 20, orderBy: {field: UPDATED_AT, direction: DESC}
    ) { totalCount nodes { number title url updatedAt } }
    closedIssues: issues(states: CLOSED) { totalCount }
    milestones(states: OPEN, first: 5, orderBy: {field: DUE_DATE, direction: ASC}) {
      nodes { title dueOn url progressPercentage }
    }
    vulnerabilityAlerts(states: OPEN, first: 100) {"""
    + _ALERTS
    + "} } }"
)
CHECKS = {"SUCCESS": "passed", "FAILURE": "failed", "ERROR": "failed"} | {
    "PENDING": "running",
    "EXPECTED": "running",
}
_UPDATERS = ("dependabot/", "renovate/")
#: What Dependabot calls where packages come from, in its branches, and what alerts call it.
_SOURCES = {"npm_and_yarn": "npm", "github_actions": "actions", "uv": "pip", "cargo": "rust"} | {
    "bundler": "rubygems",
    "gomod": "go",
}
_ONE = re.compile(r"\b(?:bump|update) (?:dependency )?(\S+) from (\S+) to (\S+)", re.IGNORECASE)
_MANY = re.compile(r"\bbump the (\S+) group\b.*?\bwith (\d+) updates?", re.IGNORECASE)
#: One point of a changelog. The heading it stands under is left out.
_NOTE = re.compile(r"^\s*[*-] +(.+)$", re.MULTILINE)
#: What a changelog puts round the words: whose it is, where it came from, and its part.
_TRIMMINGS = re.compile(
    r"\s*\(\[[^\]]*\]\([^)]*\)\)|\s+by @\S+ in https?://\S+|,? closes \[.*$"
    r"|^\*\*[^*]+:\*\*\s*|\*\*|`"
)
_LINK = re.compile(r"\[([^\]]*)\]\([^)]*\)")
_NOTES, _NOTE_LENGTH = 6, 240


class Release(Record):
    version: str
    published: str
    url: str
    #: Commits on the default branch that it does not have. Missing: nobody could say.
    since: int | None = None
    #: What is new in it, as its author wrote it.
    notes: tuple[str, ...] = ()


class Week(Record):
    """Commits on the default branch in the seven days from `start`."""

    start: str
    commits: int


class Deployment(Record):
    environment: str
    at: str
    state: Literal["live", "failed", "deploying", "stopped"]
    url: str = ""
    log: str = ""
    by: str = ""
    commit: str = ""
    #: The release that is that commit. Empty: none is.
    version: str = ""


class Issue(Record):
    number: int
    title: str
    url: str
    updated: str


class Commit(Record):
    title: str
    at: str
    url: str


class Update(Record):
    """Which package a pull request brings up to date."""

    package: str
    old: str = ""
    new: str = ""
    #: Packages in it. More than one: `package` is the name of the group.
    count: int = 1
    #: Where it is published, such as `pip` or `npm`. Empty: that is not said.
    ecosystem: str = ""


Checks = Literal["passed", "failed", "running", "none"]


class Change(Record):
    """An open pull request, whoever opened it."""

    number: int
    title: str
    url: str
    author: str
    draft: bool
    updated: str
    checks: Checks
    #: Where it comes from. Empty: a repository of somebody else, whose branches may have any name.
    branch: str = ""
    update: Update | None = None


class Over(Record):
    """A pull request that was merged or closed."""

    number: int
    title: str
    url: str
    state: Literal["merged", "closed"]
    branch: str


class Milestone(Record):
    title: str
    url: str
    due: str | None
    #: From 0 to 1.
    done: float


class Alert(Record):
    """A package with a known hole."""

    package: str
    severity: Literal["low", "moderate", "high", "critical"]
    #: The first version without it. Empty: there is none yet.
    fixed: str
    url: str
    #: Where it is published, such as `pip` or `npm`.
    ecosystem: str = ""
    #: The file that asks for it.
    manifest: str = ""


class Development(Record):
    #: What it is, in the words of its page on GitHub.
    about: str = ""
    homepage: str = ""
    language: str = ""
    private: bool = False
    #: The newest first. Only of that one it is known what came after it.
    releases: tuple[Release, ...] = ()
    #: The oldest first, and this week last.
    weeks: tuple[Week, ...] = ()
    commits: tuple[Commit, ...] = ()
    open: tuple[Change, ...] = ()
    #: The latest first.
    over: tuple[Over, ...] = ()
    issues: tuple[Issue, ...] = ()
    open_issues: int = 0
    closed_issues: int = 0
    milestones: tuple[Milestone, ...] = ()
    alerts: tuple[Alert, ...] = ()
    #: The newest first. What took the place of one is before it.
    deployments: tuple[Deployment, ...] = ()
    #: Whether GitHub looks for known holes here. Without that, no alert means nothing.
    #: Missing: it does not say, as to an account that may not know.
    guarded: bool | None = None
    #: What it is made of. Empty: that is not known, or it is one thing.
    parts: tuple[Part, ...] = ()
    #: What its files say of other repositories. It is told per project, once it is known whose
    #: each is.
    relations: Told = Field(default=Told(), exclude=True)


def asked(repository: str, now: dt.datetime) -> dict[str, str]:
    """The variables of `QUERY`. Weeks start on Monday, where `now` is."""
    return named(repository) | {
        f"w{week}": start.astimezone(dt.UTC).isoformat() for week, start in enumerate(_mondays(now))
    }


def named(repository: str) -> dict[str, str]:
    owner, _, name = repository.partition("/")
    return {"owner": owner, "name": name}


def _mondays(now: dt.datetime) -> list[dt.datetime]:
    """This week's first."""
    first = now.replace(hour=0, minute=0, second=0, microsecond=0) - dt.timedelta(now.weekday())
    return [first - dt.timedelta(weeks=week) for week in range(WEEKS)]


def read(
    repository: str,
    found: dict[str, Any],
    now: dt.datetime,
    parts: tuple[Part, ...] = (),
    relations: Told | None = None,
) -> Development:
    """`found` is GitHub's answer to `QUERY`. What it holds no right to is missing there."""
    branch = (found["defaultBranchRef"] or {}).get("target") or {}
    alerts = tuple(_alert(repository, each) for each in _nodes(found["vulnerabilityAlerts"]))
    serious = [each for each in alerts if each.severity in ("high", "critical")]
    return Development(
        about=found["description"] or "",
        homepage=found["homepageUrl"] or "",
        language=(found["primaryLanguage"] or {}).get("name", ""),
        private=found["isPrivate"],
        guarded=_guarded(found),
        releases=tuple(_releases(found)),
        deployments=tuple(_deployments(found)),
        weeks=tuple(_weeks(branch, now)),
        commits=tuple(
            Commit(
                title=each["message"].partition("\n")[0], at=each["committedDate"], url=each["url"]
            )
            for each in _nodes(branch.get("history"))
        ),
        open=tuple(map(_change, _nodes(found["open"]))),
        over=tuple(
            Over(
                number=each["number"],
                title=each["title"],
                url=each["url"],
                state=each["state"].lower(),
                branch=each["headRefName"],
            )
            for each in _nodes(found["over"])
            if not each["isCrossRepository"]
        ),
        issues=tuple(
            Issue(
                number=each["number"],
                title=each["title"],
                url=each["url"],
                updated=each["updatedAt"],
            )
            for each in _nodes(found["openIssues"])
        ),
        open_issues=found["openIssues"]["totalCount"],
        closed_issues=found["closedIssues"]["totalCount"],
        milestones=tuple(
            Milestone(
                title=each["title"],
                url=each["url"],
                due=each["dueOn"],
                done=each["progressPercentage"] / 100,
            )
            for each in _nodes(found["milestones"])
        ),
        alerts=alerts,
        parts=with_holes(parts, ((each.manifest, each.package) for each in serious)),
        relations=relations or Told(),
    )


def _guarded(found: dict[str, Any]) -> bool | None:
    is_on = found["hasVulnerabilityAlertsEnabled"]
    return None if is_on and found["vulnerabilityAlerts"] is None else is_on


def _nodes(connection: dict[str, Any] | None) -> list[dict[str, Any]]:
    return [each for each in (connection or {}).get("nodes") or () if each]


def _weeks(branch: dict[str, Any], now: dt.datetime) -> Iterator[Week]:
    """Each count is of all commits since then, so that the later ones are taken off."""
    if "w0" not in branch:
        return
    totals = [0, *(branch[f"w{week}"]["totalCount"] for week in range(WEEKS))]
    counted = [after - before for before, after in pairwise(totals)]
    for start, commits in reversed(list(zip(_mondays(now), counted, strict=True))):
        yield Week(start=start.astimezone(dt.UTC).isoformat(), commits=commits)


def _releases(found: dict[str, Any]) -> Iterator[Release]:
    latest = found["latestRelease"]
    if not latest:
        return
    yield _release(latest)
    for each in _nodes(found["releases"]):
        is_earlier = each["publishedAt"] and each["publishedAt"] < latest["publishedAt"]
        if is_earlier and not each["isDraft"] and not each["isPrerelease"]:
            yield _release(each)


#: What GitHub calls the states of a deployment. One that another replaced went well.
_STATES: dict[str, Literal["live", "failed", "deploying", "stopped"]] = {
    "SUCCESS": "live",
    "INACTIVE": "live",
    "FAILURE": "failed",
    "ERROR": "failed",
    "IN_PROGRESS": "deploying",
    "QUEUED": "deploying",
    "PENDING": "deploying",
    "WAITING": "deploying",
}


def _deployments(found: dict[str, Any]) -> Iterator[Deployment]:
    releases = {
        (each.get("tagCommit") or {}).get("oid"): each["tagName"]
        for each in _nodes(found["releases"])
    }
    for each in _nodes(found.get("deployments")):
        status = each["latestStatus"] or {}
        commit = (each["commit"] or {}).get("oid", "")
        yield Deployment(
            environment=each["environment"] or "",
            at=each["createdAt"],
            state=_STATES.get(status.get("state", "PENDING"), "stopped"),
            url=status.get("environmentUrl") or "",
            log=status.get("logUrl") or "",
            by=(each["creator"] or {}).get("login", ""),
            commit=commit,
            version=releases.get(commit, "") if commit else "",
        )


def _release(found: dict[str, Any]) -> Release:
    compared = (found.get("tag") or {}).get("compare")
    return Release(
        version=found["tagName"],
        published=found["publishedAt"],
        url=found["url"],
        since=compared["aheadBy"] if compared else None,
        notes=notes(found["description"] or ""),
    )


def notes(text: str) -> tuple[str, ...]:
    """The points of a changelog in plain words, each once."""
    plain = (_LINK.sub(r"\1", _TRIMMINGS.sub("", point)).strip() for point in _NOTE.findall(text))
    each = dict.fromkeys(point[:_NOTE_LENGTH] for point in plain if point)
    return tuple(islice(each, _NOTES))


def _change(found: dict[str, Any]) -> Change:
    commits = _nodes(found["commits"])
    checks = commits[0]["commit"]["statusCheckRollup"] if commits else None
    return Change(
        number=found["number"],
        title=found["title"],
        url=found["url"],
        author=(found["author"] or {}).get("login", ""),
        draft=found["isDraft"],
        updated=found["updatedAt"],
        checks=CHECKS.get(checks["state"], "none") if checks else "none",
        branch="" if found["isCrossRepository"] else found["headRefName"],
        update=_updated(found["title"], found["headRefName"]),
    )


def _updated(title: str, branch: str) -> Update | None:
    if not branch.startswith(_UPDATERS):
        return None
    updater, source, *_ = branch.split("/")
    source = _SOURCES.get(source, source) if updater == "dependabot" else ""
    return update(title).model_copy(update={"ecosystem": source})


def update(title: str) -> Update:
    """What an updater says in the title of its pull request."""
    title = title.replace("`", "")
    if many := _MANY.search(title):
        return Update(package=many[1], count=int(many[2]))
    if one := _ONE.search(title):
        return Update(package=one[1], old=one[2], new=one[3])
    return Update(package=title)


def _alert(repository: str, found: dict[str, Any]) -> Alert:
    hole = found["securityVulnerability"]
    return Alert(
        package=hole["package"]["name"],
        severity=hole["severity"].lower(),
        fixed=(hole["firstPatchedVersion"] or {}).get("identifier", ""),
        url=f"https://github.com/{repository}/security/dependabot/{found['number']}",
        ecosystem=(hole["package"].get("ecosystem") or "").lower(),
        manifest=found.get("vulnerableManifestPath") or "",
    )
