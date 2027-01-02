"""One Worker at Cloudflare: its versions and who put them there, what it is bound to, and what it
last failed with.
"""

import datetime as dt
import re
from collections.abc import Mapping
from concurrent.futures import ThreadPoolExecutor
from typing import Any

from touchstone import cloudflare
from touchstone.records import Record

_DEPLOYS, _VERSIONS, _ISSUES = 10, 25, 20
_BEFORE = dt.timedelta(days=7)
#: How Cloudflare lets one be called. Nothing else gets into a query.
_NAME = re.compile(r"[A-Za-z0-9_-]+")
#: Which word of a binding says what it leads to. What a variable says is never told.
_TO = {
    "r2_bucket": ("r2", "bucket_name"),
    "d1": ("d1", "database_id"),
    "kv_namespace": ("kv", "namespace_id"),
    "durable_object_namespace": ("objects", "namespace_id"),
    "queue": ("queue", "queue_name"),
    "service": ("service", "service"),
    "workflow": ("workflow", "workflow_name"),
    "analytics_engine": ("analytics", "dataset"),
}
_VARIABLES = frozenset({"plain_text", "json", "secret_text", "secret_key"})


class Binding(Record):
    #: Under which name its code finds it.
    name: str
    #: One of `cloudflare_stores.Kind`, `service`, `variable`, or as Cloudflare calls it.
    kind: str
    #: The number or the name of what it leads to, as its list has it.
    to: str = ""


class Deploy(Record):
    """Something that visitors got from then on."""

    version: str
    #: Counted from the first. None: it is too long ago to say.
    number: int | None = None
    at: str
    #: Who, without where their mail is.
    by: str = ""
    #: `wrangler`, `dash`, `api` and so on.
    source: str = ""
    note: str = ""
    #: Other versions are given out beside it.
    is_split: bool = False


class Issue(Record):
    id: str
    title: str
    count: int
    last: str


class Details(Record):
    #: The newest first, which is what runs.
    deploys: tuple[Deploy, ...] = ()
    bindings: tuple[Binding, ...] = ()
    #: Of the last seven days. None: the login may not read them, or they are switched off.
    issues: tuple[Issue, ...] | None = None


def read(account: str, name: str) -> Details:
    own = ("--worker", name)
    with ThreadPoolExecutor(max_workers=3) as pool:
        versions = pool.submit(
            lambda: cloudflare.ask(
                *("workers", "versions", "list", *own, "--per-page", str(_VERSIONS)),
                account=account,
            )
        )
        issues = pool.submit(_issues, account, name)
        deploys = deployed(account, name)
        known = versions.result()
        numbers = {each["id"]: each.get("number") for each in known}
        running = deploys[0].version if deploys else ""
        now = next((each for each in known if each["id"] == running), known[0] if known else {})
        return Details(
            deploys=tuple(
                each.model_copy(update={"number": numbers.get(each.version)}) for each in deploys
            ),
            bindings=_bindings(now),
            issues=issues.result(),
        )


def bindings(account: str, name: str) -> tuple[Binding, ...]:
    words = ("workers", "versions", "get", "latest", "--worker", name)
    return _bindings(cloudflare.ask(*words, account=account))


def deployed(account: str, name: str) -> tuple[Deploy, ...]:
    words = ("workers", "deployments", "list", "--worker", name, "--per-page", str(_DEPLOYS))
    return tuple(_deploy(each) for each in cloudflare.ask(*words, account=account)["deployments"])


def _deploy(told: Mapping[str, Any]) -> Deploy:
    versions, notes = told["versions"], told.get("annotations") or {}
    return Deploy(
        version=max(versions, key=lambda each: each["percentage"])["version_id"],
        at=told["created_on"],
        by=(told.get("author_email") or "").partition("@")[0],
        source=told.get("source") or "",
        note=notes.get("workers/message") or "",
        is_split=len(versions) > 1,
    )


def _bindings(version: Mapping[str, Any]) -> tuple[Binding, ...]:
    found = []
    for name, told in (version.get("env") or {}).items():
        type_ = told.get("type") or ""
        if type_ in _VARIABLES:
            found.append(Binding(name=name, kind="variable"))
            continue
        kind, word = _TO.get(type_, (type_, ""))
        found.append(Binding(name=name, kind=kind, to=str(told.get(word) or "")))
    return tuple(found)


def _issues(account: str, name: str) -> tuple[Issue, ...] | None:
    if not _NAME.fullmatch(name):
        return None
    now = dt.datetime.now(dt.UTC)
    query = (
        "SELECT fingerprint AS id, errorTitle AS title, count() AS amount, max(timestamp) AS last "
        f"FROM logs.issues WHERE scriptName = '{name}' GROUP BY id, title "
        f"ORDER BY last DESC LIMIT {_ISSUES}"
    )
    try:
        told = cloudflare.rows(query, account, now - _BEFORE, now)
    except RuntimeError:
        return None
    return tuple(
        Issue(
            id=each["id"],
            title=each["title"],
            count=int(each["amount"]),
            last=_moment(each["last"]),
        )
        for each in told
    )


def _moment(text: str) -> str:
    return text if text.endswith("Z") else f"{text.replace(' ', 'T')}Z"
