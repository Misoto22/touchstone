"""The workflow files of a repository as they are now: what starts each, and where it delivers to.

A name says little: a workflow called `Site` or `CI` may deploy in one job of it. So its steps are
read for the commands and actions that bring something to people, and the name is the last hint.
"""

import re
from collections.abc import Iterator, Mapping
from typing import Any

from touchstone.ci_plan import Map, is_map, load
from touchstone.records import Record

#: All files at once, which is one request for a repository however many it has.
QUERY = """query($owner: String!, $name: String!) {
  repository(owner: $owner, name: $name) {
    object(expression: "HEAD:.github/workflows") {
      ... on Tree { entries { name object { ... on Blob { text } } } }
    }
  }
}"""
FOLDER = ".github/workflows/"
#: What brings something out, and who has it then. The first that fits a step counts.
_WAYS: tuple[tuple[str, re.Pattern[str]], ...] = tuple(
    (host, re.compile(pattern, re.IGNORECASE))
    for host, pattern in (
        (
            "cloudflare",
            r"cloudflare/(?:wrangler|pages)-action|\bwrangler\b[^\n|;&]*\b(?:deploy|publish)\b",
        ),
        ("vercel", r"vercel-action|\bvercel\b[^\n|;&]*(?:\bdeploy\b|--prod\b|\bpromote\b)"),
        ("pages", r"actions/deploy-pages|peaceiris/actions-gh-pages"),
        (
            "appstore",
            r"\bfastlane\b[^\n|;&]*\b(?:release|beta|deliver|pilot|upload\w*|testflight)\b"
            r"|\baltool\b[^\n]*--upload|upload-testflight|\bnotarytool\b|\basc\b[^\n]*\bupload\b",
        ),
        ("pypi", r"gh-action-pypi-publish|\b(?:uv|poetry|flit|hatch) publish\b|\btwine upload\b"),
        ("npm", r"\b(?:npm|pnpm|yarn|bun)\b[^\n|;&]*\bpublish\b|changesets/action"),
        ("crates", r"\bcargo publish\b"),
        ("fly", r"\b(?:fly|flyctl) deploy\b"),
        (
            "docker",
            r"appleboy/ssh-action|\bdocker[ -]compose\b[^\n]*\bup\b|\bdocker stack deploy\b",
        ),
        ("aws", r"\b(?:sam|cdk) deploy\b|amazon-ecs-deploy|\baws s3 sync\b"),
        ("kubernetes", r"\bkubectl\b[^\n]*\b(?:apply|set image)\b|\bhelm upgrade\b"),
        ("registry", r"\bdocker(?: buildx)?\b[^\n]*(?:\bpush\b|--push\b)"),
        ("github", r"action-gh-release|release-please-action|\bgh release create\b"),
    )
)
#: An image that is built counts only where it is also pushed somewhere.
_IMAGE = "docker/build-push-action"
_DRY = re.compile(r"--dry-run\b")
_NAMED = re.compile(r"(?<![a-z])(?:deploy|release|publish|ship|cd)(?![a-z])", re.IGNORECASE)
#: What is not meant to bring anything out by itself, whatever it is called.
_NEVER = re.compile(r"(?<![a-z])(?:lint|check|test|preview|dry)(?![a-z])", re.IGNORECASE)
_STARTS = ("push", "pull_request", "pull_request_target", "schedule", "workflow_dispatch")
_INPUTS = 25


class Goal(Record):
    """Where something is brought to. Either may be empty, where the file does not say it."""

    host: str
    environment: str = ""


class Input(Record):
    """What a workflow asks of whoever starts it by hand."""

    name: str
    about: str = ""
    kind: str = "string"
    choices: tuple[str, ...] = ()
    usual: str = ""
    is_needed: bool = False


class Flow(Record):
    """One file."""

    path: str
    name: str
    #: The events that start it, such as `push`.
    starts: tuple[str, ...] = ()
    delivers: bool = False
    to: tuple[Goal, ...] = ()
    inputs: tuple[Input, ...] = ()

    @property
    def by_hand(self) -> bool:
        return "workflow_dispatch" in self.starts


def read(told: Mapping[str, Any] | None) -> tuple[Flow, ...]:
    """What `QUERY` brought, by the names of the files."""
    files = {
        f"{FOLDER}{each['name']}": (each.get("object") or {}).get("text") or ""
        for each in (told or {}).get("entries") or ()
        if each["name"].endswith((".yml", ".yaml"))
    }
    return flows(files)


def flows(files: Mapping[str, str]) -> tuple[Flow, ...]:
    loaded = {path: load(text) for path, text in files.items()}
    return tuple(_flow(path, told, loaded) for path, told in sorted(loaded.items()) if told)


def _flow(path: str, told: Map, loaded: Mapping[str, Map]) -> Flow:
    # YAML takes a bare `on` for yes.
    starts = told.get("on", told.get(True))  # type: ignore[call-overload]
    events = (starts,) if isinstance(starts, str) else tuple(starts or ())
    by_hand = starts.get("workflow_dispatch") if is_map(starts) else None
    goals = tuple(dict.fromkeys(_goals(told, loaded, frozenset({path}))))
    name = told.get("name")
    shown = name if isinstance(name, str) and name else path.removeprefix(FOLDER)
    words = f"{path.removeprefix(FOLDER)} {shown}"
    is_called = bool(_NAMED.search(words)) and not _NEVER.search(words)
    return Flow(
        path=path,
        name=shown,
        starts=tuple(str(each) for each in events),
        delivers=bool(goals) or is_called,
        to=goals,
        inputs=tuple(_inputs(by_hand.get("inputs"))) if is_map(by_hand) else (),
    )


def _goals(told: Map, loaded: Mapping[str, Map], seen: frozenset[str]) -> Iterator[Goal]:
    jobs = told.get("jobs")
    for job in jobs.values() if is_map(jobs) else ():
        if not is_map(job):
            continue
        place = job.get("environment")
        place = place.get("name") if is_map(place) else place
        # One that only the run knows is still one.
        environment = place if isinstance(place, str) and "${{" not in place else ""
        called = job.get("uses")
        if isinstance(called, str):
            further = called.removeprefix("./")
            if further in loaded and further not in seen:
                inner = tuple(_goals(loaded[further], loaded, seen | {further}))
                yield from inner
            continue
        hosts = tuple(dict.fromkeys(_hosts(job.get("steps"))))
        yield from (Goal(host=host, environment=environment) for host in hosts)
        if place and not hosts:
            yield Goal(host="", environment=environment)


def _hosts(steps: Any) -> Iterator[str]:
    for step in steps if isinstance(steps, list) else ():
        if not is_map(step):
            continue
        uses, run = str(step.get("uses") or ""), str(step.get("run") or "")
        given = step.get("with")
        given = given if is_map(given) else {}
        if uses.startswith(_IMAGE):
            if given.get("push", False) not in (False, "false"):
                yield "registry"
            continue
        words = [uses, *(line for line in run.splitlines() if not _DRY.search(line))]
        if "wrangler-action" in uses and not _deploys(given.get("command")):
            continue
        for word in words:
            if found := next((host for host, way in _WAYS if way.search(word)), None):
                yield found


def _deploys(command: Any) -> bool:
    """What the action of Cloudflare does without being told is to deploy."""
    told = str(command or "deploy")
    return bool(re.search(r"\b(?:deploy|publish)\b", told)) and not _DRY.search(told)


def _inputs(told: Any) -> Iterator[Input]:
    for name, about in list(told.items())[:_INPUTS] if is_map(told) else ():
        each = about if is_map(about) else {}
        options = each.get("options")
        usual = each.get("default")
        yield Input(
            name=str(name),
            about=str(each.get("description") or "")[:200],
            kind=str(each.get("type") or "string"),
            choices=tuple(map(str, options)) if isinstance(options, list) else (),
            usual=str(usual).lower() if isinstance(usual, bool) else str(usual or ""),
            is_needed=each.get("required") is True,
        )
