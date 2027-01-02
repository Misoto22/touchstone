"""The pull request of a branch: how far its checks are, and whether it can be merged."""

from collections.abc import Iterator
from typing import Any, Literal

from pydantic import computed_field

from touchstone import ci_jobs, development
from touchstone.ci_jobs import State
from touchstone.development import Checks, Development
from touchstone.forge import way_to_merge
from touchstone.records import Record

Stand = Literal["open", "draft", "merged", "closed"]
#: Whether GitHub would merge it. `rough`: it would, although not every check has passed.
Way = Literal["ready", "rough", "behind", "conflicts", "blocked", "unknown"]

#: Of one branch the last few, for an older one may have been closed and another opened.
QUERY = """
query($owner: String!, $name: String!, $branch: String!) {
  repository(owner: $owner, name: $name) {
    squashMergeAllowed mergeCommitAllowed rebaseMergeAllowed viewerPermission
    defaultBranchRef { name }
    pullRequests(
      headRefName: $branch, first: 5, orderBy: {field: CREATED_AT, direction: DESC}
    ) {
      nodes {
        number title url state isDraft isCrossRepository baseRefName headRefOid
        mergeable mergeStateStatus reviewDecision
        reviewThreads(first: 100) { nodes { isResolved } }
        commits(last: 1) { nodes { commit { statusCheckRollup {
          state
          contexts(first: 100) { nodes {
            __typename
            ... on CheckRun {
              databaseId name status conclusion startedAt completedAt detailsUrl
              checkSuite { workflowRun { workflow { name } } }
            }
            ... on StatusContext { context state targetUrl createdAt }
          } }
        } } } }
      }
    }
  }
}
"""
_WAYS: dict[str, Way] = {
    "CLEAN": "ready",
    "HAS_HOOKS": "ready",
    "UNSTABLE": "rough",
    "BEHIND": "behind",
    "DIRTY": "conflicts",
    "BLOCKED": "blocked",
    "DRAFT": "blocked",
}
_STATUS: dict[str, State] = {"SUCCESS": "passed", "PENDING": "running", "EXPECTED": "running"}
_WRITES = ("ADMIN", "MAINTAIN", "WRITE")
#: What somebody has to look at comes first.
_ORDER: tuple[State, ...] = ("failed", "unstarted", "waiting", "running", "queued", "cancelled")


class Brief(Record):
    """As much of it as a list shows."""

    number: int
    title: str
    url: str
    state: Stand
    checks: Checks = "none"


class Check(Record):
    name: str
    #: The workflow that it belongs to, or empty.
    workflow: str
    state: State
    #: Missing: there is no page of it.
    url: str | None = None
    started: str | None = None
    finished: str | None = None
    #: By which GitHub gives its log. Missing where it has none.
    run: int | None = None


class Pull(Brief):
    base: str = ""
    #: The commit that all of this is said of.
    head: str = ""
    way: Way = "unknown"
    #: How it would be merged: `squash`, `merge` or `rebase`. Empty: not from here.
    method: str = ""
    review: Literal["approved", "asked", "refused", "none"] = "none"
    #: Conversations about its lines that nobody has settled.
    unresolved: int = 0
    #: Missing until GitHub was asked for this one.
    runs: tuple[Check, ...] | None = None

    @computed_field
    @property
    def can_merge(self) -> bool:
        return self.state == "open" and self.way in ("ready", "rough") and bool(self.method)

    @computed_field
    @property
    def can_mend(self) -> bool:
        """Something is wrong with it that an agent can do something about."""
        is_open = self.state in ("open", "draft")
        has_failed = any(run.state == "failed" for run in self.runs or ())
        return is_open and (has_failed or self.way == "conflicts")


class Found(Record):
    """What GitHub says of a branch. Without a pull request, it has none."""

    pull: Pull | None = None


def briefs(along: Development) -> Iterator[tuple[str, Brief]]:
    """Those that are known with a repository, by branch. What counts most comes last."""
    for each in reversed(along.over):
        about = each.model_dump(exclude={"branch"})
        yield each.branch, Brief.model_validate(about)
    for change in reversed(along.open):
        if change.branch:
            yield (
                change.branch,
                Brief(
                    number=change.number,
                    title=change.title,
                    url=change.url,
                    state="draft" if change.draft else "open",
                    checks=change.checks,
                ),
            )


def read(found: dict[str, Any], branch: str) -> Found:
    """`found` is GitHub's answer to `QUERY`."""
    if (found["defaultBranchRef"] or {}).get("name") == branch:
        # What goes from there into another branch is a release, and not the work of a session.
        return Found()
    # Anybody may call a branch of their own so.
    ours = [each for each in found["pullRequests"]["nodes"] if not each["isCrossRepository"]]
    one = next((each for each in ours if each["state"] == "OPEN"), ours[0] if ours else None)
    return Found(pull=_pull(one, found) if one else None)


def _pull(one: dict[str, Any], repository: dict[str, Any]) -> Pull:
    commits = one["commits"]["nodes"]
    rollup = (commits[0]["commit"]["statusCheckRollup"] if commits else None) or {}
    runs = [_check(each) for each in (rollup.get("contexts") or {}).get("nodes") or () if each]
    runs.sort(key=lambda run: (_rank(run.state), run.started or "", run.name))
    state: Stand = "draft" if one["isDraft"] else "open"
    may = repository["viewerPermission"] in _WRITES
    reviews = {"APPROVED": "approved", "CHANGES_REQUESTED": "refused", "REVIEW_REQUIRED": "asked"}
    return Pull(
        number=one["number"],
        title=one["title"],
        url=one["url"],
        state=state if one["state"] == "OPEN" else one["state"].lower(),
        checks="failed"
        if any(run.state == "failed" for run in runs)
        else development.CHECKS.get(rollup.get("state", ""), "none"),
        base=one["baseRefName"],
        head=one["headRefOid"],
        way="conflicts"
        if one["mergeable"] == "CONFLICTING"
        else _WAYS.get(one["mergeStateStatus"], "unknown"),
        method=way_to_merge(
            squash=repository["squashMergeAllowed"],
            merge=repository["mergeCommitAllowed"],
            rebase=repository["rebaseMergeAllowed"],
        )
        if may
        else "",
        review=reviews.get(one["reviewDecision"] or "", "none"),
        unresolved=sum(not each["isResolved"] for each in one["reviewThreads"]["nodes"]),
        runs=tuple(runs),
    )


def _rank(state: State) -> int:
    return _ORDER.index(state) if state in _ORDER else len(_ORDER)


def _page(address: str | None) -> str | None:
    """Any program may say where its check is told of, so only what a browser opens is passed on."""
    return address if address and address.startswith(("https://", "http://")) else None


def _check(told: dict[str, Any]) -> Check:
    if told["__typename"] != "CheckRun":
        return Check(
            name=told["context"],
            workflow="",
            state=_STATUS.get(told["state"], "failed"),
            url=_page(told["targetUrl"]),
            started=told["createdAt"],
        )
    flow = ((told["checkSuite"] or {}).get("workflowRun") or {}).get("workflow") or {}
    return Check(
        name=told["name"],
        workflow=flow.get("name") or "",
        state=ci_jobs.state_of(told["status"].lower(), (told["conclusion"] or "").lower()),
        url=_page(told["detailsUrl"]),
        started=told["startedAt"],
        finished=told["completedAt"],
        run=told["databaseId"],
    )
