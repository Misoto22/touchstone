"""Pull requests on GitHub, through the operator's signed-in `gh`."""

import dataclasses
import json
import os
import re
from collections.abc import Iterator, Mapping
from pathlib import Path
from typing import Any

from touchstone.command import Result, run
from touchstone.conversation import Check, Comment, Conversation, Update, origin
from touchstone.journal import OPEN, Known

PREFIX = "touchstone/"
_PAGE = 100
_UPDATER = "dependabot[bot]"
_PAGES = 10
#: Conclusions that say something about the code. The others say that a check was
#: cancelled, or waits for a person.
_FAILED = ("FAILURE", "TIMED_OUT", "ERROR")
_LOG = 3_000
_COLOURED = "--allow-escape-sequences"
_NOISE = re.compile(r"^\ufeff?\d{4}-\d\d-\d\dT[\d:.]+Z |\x1b\[[\d;]*m")
_CHECKS = """
fragment checks on StatusCheckRollup {
  contexts(first: 100) {
    nodes {
      __typename
      ... on CheckRun { databaseId name status conclusion }
      ... on StatusContext { context state }
    }
  }
}
"""
_COMMIT = """
query($owner: String!, $name: String!, $commit: GitObjectID!) {
  repository(owner: $owner, name: $name) {
    object(oid: $commit) { ... on Commit { statusCheckRollup { ...checks } } }
  }
}
"""
_TALK = """
query($owner: String!, $name: String!, $number: Int!, $main: String!) {
  repository(owner: $owner, name: $name) {
    object(expression: $main) { ... on Commit { statusCheckRollup { ...checks } } }
    pullRequest(number: $number) {
      url state isDraft isCrossRepository headRefName headRefOid body
      commits(first: 100) {
        nodes { commit { author { email } parents(first: 1) { nodes { oid } } } }
      }
      tip: commits(last: 1) {
        nodes {
          commit {
            checkSuites(first: 100) { nodes { status workflowRun { databaseId } } }
            statusCheckRollup { ...checks }
          }
        }
      }
      comments(last: 100) { nodes { ...said } }
      reviews(last: 50) { nodes { state ...said } }
      reviewThreads(last: 50) {
        nodes { isResolved path line comments(last: 20) { nodes { ...said } } }
      }
    }
  }
}
fragment said on Comment {
  id body createdAt viewerDidAuthor author { __typename login }
}
"""


class ForgeError(RuntimeError):
    """GitHub refused, or could not be asked."""


def gh(*arguments: str, stdin: str = "", timeout: float = 120) -> Result:
    """One call of `gh`, with the whole environment: it has several ways to be signed in."""

    def call(*more: str) -> Result:
        argv = ["gh", *arguments[:1], *more, *arguments[1:]]
        return run(argv, cwd=Path.cwd(), env=os.environ, stdin=stdin, timeout=timeout)

    result = call()
    # Logs have colours, which it gives away only when it is told to. Earlier ones do not know how.
    return call(_COLOURED) if not result.ok and _COLOURED in result.stderr else result


def send(path: str, body: Mapping[str, Any] | None = None) -> None:
    """Have GitHub do something, once. What it answers says nothing that is not read later."""
    result = gh("api", path, "--method", "POST", "--input", "-", stdin=json.dumps(body or {}))
    if not result.ok:
        raise ForgeError(f"GitHub refused: {result.tail()}")


class GitHub:
    def __init__(self, repository: str, branch: str) -> None:
        self._repository = repository
        self._branch = branch

    def check(self) -> str:
        """Why GitHub cannot be used, or nothing."""
        try:
            self._api("branches?per_page=1")
        except ForgeError as error:
            return str(error)
        return ""

    def login(self) -> str:
        """The GitHub account that `gh` is signed in with."""
        return self._gh("api", "user", "--jq", ".login").strip()

    def level(self, login: str) -> str:
        """What GitHub lets this account do with the repository."""
        found = self._api(f"collaborators/{login}/permission")
        return str(found.get("role_name") or found.get("permission") or "")

    def find(self, branch: str) -> dict[str, Any] | None:
        """The pull request from `branch`, in whatever state it is."""
        owner = self._repository.split("/")[0]
        found = self._api(f"pulls?state=all&head={owner}:{branch}")
        return found[0] if found else None

    def open(self, *, branch: str, base: str, title: str, body: str, draft: bool) -> dict[str, Any]:
        fields = {"head": branch, "base": base, "title": title, "body": body, "draft": draft}
        return self._api("pulls", method="POST", body=fields)

    def pull(self, number: int) -> dict[str, Any]:
        return self._api(f"pulls/{number}")

    def ready(self, number: int) -> None:
        self._gh("pr", "ready", str(number), "--repo", self._repository)

    def unready(self, number: int) -> None:
        self._gh("pr", "ready", str(number), "--undo", "--repo", self._repository)

    def comment(self, number: int, body: str) -> None:
        self._api(f"issues/{number}/comments", method="POST", body={"body": body})

    def conversation(self, number: int) -> Conversation:
        """Everything said about a pull request, by people and by checks."""
        main = f"refs/heads/{self._branch}"
        try:
            return _conversation(number, self._query(_TALK, number=number, main=main))
        except ValueError, KeyError, TypeError, IndexError:
            raise ForgeError(f"GitHub's answer about {number} could not be read") from None

    def broken(self, commit: str) -> tuple[Check, ...]:
        """The checks that failed on a commit."""
        try:
            checks = _checks(self._query(_COMMIT, commit=commit)["object"])
            return tuple(
                Check(_name(check), check.get("databaseId")) for check in checks if _failed(check)
            )
        except ValueError, KeyError, TypeError:
            raise ForgeError(f"GitHub's answer about {commit} could not be read") from None

    def log(self, check: Check) -> str | None:
        """The end of what a failed check wrote. `None`: it never ran, so it says nothing."""
        if check.run is None:
            return "(it has no log)"
        # A job of GitHub Actions has the number of its check run.
        job = f"actions/jobs/{check.run}"
        try:
            if not self._api(job)["steps"]:
                # No machine, or an account that cannot pay for one.
                return None
            return _relevant(self._gh("api", f"repos/{self._repository}/{job}/logs"))
        except ForgeError:
            # Another app's check, or a log that is gone.
            run = f"check-runs/{check.run}"
            output = self._api(run).get("output") or {}
            notes = [note["message"] for note in self._api(f"{run}/annotations")]
            parts = [output.get("title"), output.get("summary"), *notes]
            text = "\n".join(part for part in parts if part)
            return text.strip()[:_LOG] or "(its log cannot be read)"

    def merge(self, number: int, head: str) -> None:
        """Merge exactly `head`. GitHub refuses if the branch has moved, or a rule is not kept."""
        allowed = json.loads(self._gh("api", f"repos/{self._repository}"))
        way = way_to_merge(
            squash=allowed.get("allow_squash_merge"),
            merge=allowed.get("allow_merge_commit"),
            rebase=allowed.get("allow_rebase_merge"),
        )
        if not way:
            raise ForgeError("the repository allows no way to merge")
        body = {"sha": head, "merge_method": way}
        self._api(f"pulls/{number}/merge", method="PUT", body=body)

    def close(self, number: int) -> None:
        self._api(f"pulls/{number}", method="PATCH", body={"state": "closed"})

    def updates(self) -> tuple[Update, ...]:
        """The open pull requests of Dependabot, and whether each closes a known hole."""
        found = self._api(f"pulls?state=open&base={self._branch}&per_page={_PAGE}")
        pulls = [pull for pull in found if (pull["user"] or {}).get("login") == _UPDATER]
        holes = self._holes() if pulls else set()
        return tuple(
            Update(
                number=pull["number"],
                title=pull["title"],
                url=pull["html_url"],
                created=pull["created_at"],
                is_pressing=not holes.isdisjoint(re.findall(r"[\w@./-]+", pull["title"])),
            )
            for pull in pulls
        )

    def _holes(self) -> set[str]:
        """The packages with a known hole. Where GitHub does not tell, none is pressing."""
        try:
            alerts = self._api(f"dependabot/alerts?state=open&per_page={_PAGE}")
        except ForgeError:
            return set()
        return {alert["security_vulnerability"]["package"]["name"] for alert in alerts}

    def findings(self, known: tuple[Known, ...]) -> tuple[Known, ...]:
        """Findings whose pull request says something the journal does not know."""
        recorded = {finding.id: finding for finding in known}
        news = []
        for pull in self._recent():
            branch, home = pull["head"]["ref"], pull["head"]["repo"]
            # Anyone can open a pull request from a fork and call its branch so.
            if not branch.startswith(PREFIX) or not home:
                continue
            if home["full_name"].casefold() != self._repository.casefold():
                continue
            earlier = recorded.get(branch.removeprefix(PREFIX))
            state, reason = _standing(pull)
            if earlier is None:
                news.append(self._foreign(pull, state, reason))
            elif _differs(earlier.state, state):
                news.append(_moved(earlier, state, reason, pull["number"]))
        return tuple(news)

    def _recent(self) -> Iterator[dict[str, Any]]:
        """The pull requests that changed last, as many as are worth the time."""
        for page in range(1, _PAGES + 1):
            order = "state=all&sort=updated&direction=desc"
            pulls = self._api(f"pulls?{order}&per_page={_PAGE}&page={page}")
            yield from pulls
            if len(pulls) < _PAGE:
                return

    def _foreign(self, pull: dict[str, Any], state: str, reason: str) -> Known:
        source = origin(pull["body"] or "")
        files = self._api(f"pulls/{pull['number']}/files?per_page=100")
        return Known(
            id=pull["head"]["ref"].removeprefix(PREFIX),
            title=source.finding.title if source else pull["title"],
            summary="",
            state=state,
            reason=reason,
            paths=tuple(file["filename"] for file in files),
            pull=pull["number"],
            loop=source.loop if source else "",
        )

    def _query(self, query: str, **variables: Any) -> dict[str, Any]:
        owner, name = self._repository.split("/")
        asked = {"query": query + _CHECKS, "variables": {"owner": owner, "name": name} | variables}
        answer = json.loads(self._gh("api", "graphql", "--input", "-", stdin=json.dumps(asked)))
        return answer["data"]["repository"]

    def _api(self, path: str, *, method: str = "GET", body: dict[str, Any] | None = None) -> Any:
        send = ("--method", method, "--input", "-") if body is not None else ()
        text = json.dumps(body) if body is not None else ""
        answer = self._gh("api", f"repos/{self._repository}/{path}", *send, stdin=text)
        try:
            return json.loads(answer)
        except json.JSONDecodeError:
            raise ForgeError(f"GitHub's answer about {path} could not be read") from None

    def _gh(self, *arguments: str, stdin: str = "") -> str:
        result = gh(*arguments, stdin=stdin)
        if not result.ok:
            raise ForgeError(f"gh {arguments[0]} failed: {result.tail()}")
        return result.stdout


def way_to_merge(*, squash: bool | None, merge: bool | None, rebase: bool | None) -> str:
    """The first that a repository allows, as GitHub calls it. Empty: none."""
    ways = (("squash", squash), ("merge", merge), ("rebase", rebase))
    return next((way for way, is_allowed in ways if is_allowed), "")


def _differs(recorded: str, actual: str) -> bool:
    """Whether GitHub knows better. The journal keeps the finer word otherwise."""
    if actual == "merged":
        return recorded != "merged"
    return (recorded in OPEN) != (actual in OPEN)


def _standing(pull: dict[str, Any]) -> tuple[str, str]:
    if pull["merged_at"]:
        return "merged", "it was merged"
    if pull["state"] == "closed":
        return "closed", "it was closed on GitHub"
    return ("waiting", "its draft is open") if pull["draft"] else ("proposed", "it is open")


def _moved(earlier: Known, state: str, reason: str, number: int) -> Known:
    return dataclasses.replace(earlier, state=state, reason=reason, pull=number)


def _conversation(number: int, answer: dict[str, Any]) -> Conversation:
    pull = answer["pullRequest"]
    commits = [node["commit"] for node in pull["commits"]["nodes"]]
    said = [(node, "") for node in pull["comments"]["nodes"]]
    # An approval asks for nothing.
    said += [(node, "") for node in pull["reviews"]["nodes"] if node["state"] != "APPROVED"]
    for thread in pull["reviewThreads"]["nodes"]:
        if not thread["isResolved"]:
            place = f"{thread['path']}:{thread['line']}" if thread["line"] else thread["path"]
            said += [(node, place) for node in thread["comments"]["nodes"]]
    said.sort(key=lambda item: item[0]["createdAt"])
    broken = {_name(check) for check in _checks(answer["object"]) if _failed(check)}
    tip = pull["tip"]["nodes"][0]["commit"]
    checks = _checks(tip)
    return Conversation(
        number=number,
        url=pull["url"],
        branch=pull["headRefName"],
        open=pull["state"] == "OPEN",
        draft=pull["isDraft"],
        foreign=pull["isCrossRepository"],
        head=pull["headRefOid"],
        base=commits[0]["parents"]["nodes"][0]["oid"],
        committers=frozenset((commit["author"] or {}).get("email") or "" for commit in commits),
        body=pull["body"],
        comments=tuple(_comment(node, place) for node, place in said),
        failing=tuple(
            Check(_name(check), check.get("databaseId"))
            for check in checks
            if _failed(check) and _name(check) not in broken
        ),
        running=any(_running(check) for check in checks) or _has_more_to_come(tip),
        passed=any((each.get("conclusion") or each.get("state")) == "SUCCESS" for each in checks),
    )


def _comment(node: dict[str, Any], place: str) -> Comment:
    # The account is gone when there is no author.
    author = node["author"] or {"__typename": "", "login": "ghost"}
    return Comment(
        id=node["id"],
        author=author["login"],
        body=node["body"],
        person=author["__typename"] == "User",
        own=node["viewerDidAuthor"],
        where=place,
    )


def _checks(commit: dict[str, Any] | None) -> list[dict[str, Any]]:
    rollup = (commit or {}).get("statusCheckRollup")
    return rollup["contexts"]["nodes"] if rollup else []


def _name(check: dict[str, Any]) -> str:
    return check["name"] if check["__typename"] == "CheckRun" else check["context"]


def _failed(check: dict[str, Any]) -> bool:
    return (check.get("conclusion") or check.get("state")) in _FAILED


def _running(check: dict[str, Any]) -> bool:
    if check["__typename"] == "CheckRun":
        return check["status"] != "COMPLETED"
    return check["state"] in ("PENDING", "EXPECTED")


def _has_more_to_come(commit: dict[str, Any]) -> bool:
    """Whether a workflow goes on, whose next job has no check until the last one is done."""
    # The suite of an app that never checks anything waits for ever, and is no workflow.
    suites = (commit.get("checkSuites") or {}).get("nodes") or ()
    return any(suite["workflowRun"] and suite["status"] != "COMPLETED" for suite in suites)


def _relevant(log: str) -> str:
    """The part of an Actions log before its last error, without times and colours."""
    lines = [_NOISE.sub("", line) for line in log.splitlines()]
    errors = [number for number, line in enumerate(lines) if line.startswith("##[error]")]
    return "\n".join(lines[: errors[-1] + 1] if errors else lines)[-_LOG:]
