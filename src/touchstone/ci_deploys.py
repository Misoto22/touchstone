"""What can be deployed of a repository, where to, and how: what GitHub and its files say."""

import re
from collections.abc import Mapping
from typing import Any, Literal

from touchstone.ci_files import Flow, Input
from touchstone.control.settings import Deploy
from touchstone.records import Record

type Map = Mapping[str, Any]
_MOST = 20
QUERY = """
query($owner: String!, $name: String!) {
  repository(owner: $owner, name: $name) {
    defaultBranchRef {
      name
      target { ... on Commit {
        history(first: 20) { nodes { oid messageHeadline committedDate } } } }
    }
    environments(first: 30) { nodes { name protectionRules(first: 10) { nodes { type } } } }
    tags: refs(refPrefix: "refs/tags/", first: 20,
               orderBy: {field: TAG_COMMIT_DATE, direction: DESC}) {
      nodes { name target { oid
        ... on Commit { messageHeadline committedDate }
        ... on Tag { target { oid ... on Commit { messageHeadline committedDate } } } } }
    }
    branches: refs(refPrefix: "refs/heads/", first: 20,
                   orderBy: {field: TAG_COMMIT_DATE, direction: DESC}) {
      nodes { name target { oid ... on Commit { messageHeadline committedDate } } }
    }
  }
}"""
#: As git allows a name, without what would mean something else in an address.
REF = r"^[A-Za-z0-9_](\.?[\w/+@-])*$"
_COMMIT = re.compile(r"[0-9a-f]{40}")


class Version(Record):
    """Something that can be brought out."""

    ref: str
    kind: Literal["tag", "branch", "commit"]
    commit: str
    title: str = ""
    at: str = ""


class Environment(Record):
    name: str
    #: Somebody has to say yes before a job goes on there.
    asks: bool = False


class Way(Record):
    """One way to bring it out."""

    id: str
    kind: Literal["workflow", "compose"]
    name: str
    #: Where it can go. Empty: its file does not say it.
    environments: tuple[str, ...] = ()
    #: What can be given to it. Empty: it takes what is newest by itself.
    takes: tuple[Literal["tag", "branch", "commit"], ...] = ()
    inputs: tuple[Input, ...] = ()
    #: The machine it goes to, of those in `machines.toml`.
    machine: str = ""


class Offer(Record):
    ways: tuple[Way, ...] = ()
    environments: tuple[Environment, ...] = ()
    versions: tuple[Version, ...] = ()
    problem: str = ""


class Between(Record):
    """What is in one version and not yet in another."""

    ahead: int
    #: What the other has and this one does not: it goes back by so many.
    behind: int
    commits: tuple[Version, ...]


def read(told: Mapping[str, Any]) -> tuple[tuple[Environment, ...], tuple[Version, ...]]:
    """What `QUERY` brought."""
    main = told.get("defaultBranchRef") or {}
    versions = [
        *(_version("tag", each["name"], each["target"]) for each in _nodes(told.get("tags"))),
        *sorted(
            (
                _version("branch", each["name"], each["target"])
                for each in _nodes(told.get("branches"))
            ),
            key=lambda each: each.ref != main.get("name"),
        ),
        *(
            _version("commit", each["oid"], each)
            for each in _nodes((main.get("target") or {}).get("history"))
        ),
    ]
    environments = tuple(
        Environment(
            name=each["name"],
            asks=any(
                rule["type"] == "REQUIRED_REVIEWERS" for rule in _nodes(each.get("protectionRules"))
            ),
        )
        for each in _nodes(told.get("environments"))
    )
    return environments, tuple(versions)


def ways(
    repository: str, flows: tuple[Flow, ...], deploys: Mapping[str, Deploy], known: tuple[str, ...]
) -> tuple[Way, ...]:
    """Every way that somebody has written down. Nothing is made up here."""
    by_workflow = (
        Way(
            id=each.path,
            kind="workflow",
            name=each.name,
            environments=_named(each, known),
            # GitHub starts a workflow only where a name points to.
            takes=("tag", "branch"),
            inputs=each.inputs,
        )
        for each in flows
        if each.delivers and each.by_hand
    )
    by_hand = (
        Way(
            id=name,
            kind="compose",
            name=name,
            environments=(each.environment,),
            takes=("tag",) if each.tag else (),
            machine=each.machine,
        )
        for name, each in deploys.items()
        if each.repository.casefold() == repository.casefold()
    )
    return (*by_workflow, *by_hand)


def refused(way: Way, ref: str, environment: str, given: Mapping[str, str]) -> str:
    """Why this cannot be asked of it, or nothing."""
    if way.takes and not ref:
        return "choose a version"
    if _COMMIT.fullmatch(ref) and "commit" not in way.takes:
        return "this way takes a tag or a branch, not a commit"
    if way.environments and environment not in way.environments:
        return "it does not go to this environment"
    declared = {each.name: each for each in way.inputs}
    if unknown := [name for name in given if name not in declared]:
        return f"it has no input called {unknown[0][:60]}"
    full = chosen(way, environment, given)
    for name, each in declared.items():
        value = full.get(name, each.usual)
        if each.is_needed and not value:
            return f"{name} is needed"
        if value and each.choices and value not in each.choices:
            return f"{name} cannot be that"
        if value and each.kind == "boolean" and value not in ("true", "false"):
            return f"{name} is yes or no"
    return ""


def between(told: Mapping[str, Any]) -> Between:
    """The newest first, as everywhere else."""
    return Between(
        ahead=told["ahead_by"],
        behind=told["behind_by"],
        commits=tuple(
            Version(
                ref=each["sha"],
                kind="commit",
                commit=each["sha"],
                title=each["commit"]["message"].partition("\n")[0][:200],
                at=each["commit"]["committer"]["date"],
            )
            for each in reversed(told["commits"][-_MOST:])
        ),
    )


def _named(flow: Flow, known: tuple[str, ...]) -> tuple[str, ...]:
    """Where it goes: what its jobs say, or what it lets one choose."""
    for each in flow.inputs:
        if each.kind == "environment" and known:
            return known
        if each.name.casefold() in ("environment", "env", "target", "stage") and each.choices:
            return each.choices
    return tuple(dict.fromkeys(goal.environment for goal in flow.to if goal.environment))


def chosen(way: Way, environment: str, given: Mapping[str, str]) -> dict[str, str]:
    """Its inputs, with the environment in the one that asks for it."""
    for each in way.inputs:
        is_it = each.kind == "environment" or set(each.choices) == set(way.environments)
        if environment and way.environments and is_it:
            return {**given, each.name: environment}
    return dict(given)


def _version(kind: Literal["tag", "branch", "commit"], ref: str, target: Map) -> Version:
    # A tag with words of its own points to the commit.
    inner = target.get("target") or target
    return Version(
        ref=ref,
        kind=kind,
        commit=inner.get("oid", ""),
        title=inner.get("messageHeadline", ""),
        at=inner.get("committedDate", ""),
    )


def _nodes(told: Map | None) -> list[Map]:
    return [each for each in (told or {}).get("nodes") or () if each]
