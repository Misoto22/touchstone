"""The Workers at Cloudflare: which there are, since when, and under which names they answer.

`cf` is asked, which keeps the login. How it is asked is here too, for whoever wants to know more.
"""

import datetime as dt
import json
import re
from collections.abc import Iterable, Mapping
from pathlib import Path
from typing import Any

from touchstone.command import environment, run
from touchstone.kept import Answer, Kept
from touchstone.lately import Lately
from touchstone.records import Record

_FRESH, _PATIENCE = 120, 30
_PAGE, _PAGES = 100, 10
#: Cloudflare keeps its figures this long, and answers no longer a question.
MOST = dt.timedelta(days=31)
#: Ends of the names of Workers that are not for everybody. `wrangler` puts the environment there.
_STAGES = frozenset({"canary", "dev", "preview", "spike", "stage", "staging", "test"})
_STATUS, _SAID = re.compile(r"Status code: (\d{3})"), re.compile(r'Body: "(.*)"\s*$', re.MULTILINE)


class Refused(RuntimeError):
    """The login may not do this."""


class Worker(Record):
    name: str
    at: str
    #: Cloudflare's own numbers for it and for the account it is in.
    id: str = ""
    account: str = ""
    #: The names of the owner's that lead to it.
    domains: tuple[str, ...] = ()


class Workers:
    """Those of every account of the login. Nothing where the owner has not switched it on."""

    def __init__(self, *, is_on: bool) -> None:
        self._is_on = is_on
        self._kept = Kept(lambda _: listed(), fresh=_FRESH, at_once=1, kind=tuple[Worker, ...])

    def keep_in(self, lately: Lately) -> None:
        lately.add("workers", self._kept)

    def told(self) -> Answer[tuple[Worker, ...]]:
        return self._kept.of("workers") if self._is_on else Answer()

    def forget(self) -> None:
        self._kept.forget()


def listed() -> tuple[Worker, ...]:
    found: list[Worker] = []
    for account in ask("accounts", "list"):
        for page in range(1, _PAGES + 1):
            told = ask(
                *("workers", "list", "--per-page", str(_PAGE), "--page", str(page)),
                account=account["id"],
            )
            # One that was never deployed answers nobody.
            found += [_worker(each, account["id"]) for each in told if each.get("deployed_on")]
            if len(told) < _PAGE:
                break
    return tuple(found)


def owned(
    workers: Iterable[Worker], declared: Mapping[str, Iterable[str]]
) -> dict[str, tuple[Worker, ...]]:
    """Whose each is. `declared` has the names that the files of each repository give theirs."""
    found: dict[str, list[Worker]] = {}
    exact = {name: repository for repository, names in declared.items() for name in names}
    # Otherwise one that is called after a repository. The longest name that fits says most.
    loose = {repository.partition("/")[2].lower(): repository for repository in declared}
    for worker in workers:
        fits = [name for name in exact if _is_of(worker.name, name)]
        if fits:
            owner = exact[max(fits, key=len)]
        elif near := [name for name in loose if _is_of(worker.name, name)]:
            owner = loose[max(near, key=len)]
        else:
            continue
        found.setdefault(owner, []).append(worker)
    return {repository: tuple(each) for repository, each in found.items()}


def _is_of(worker: str, name: str) -> bool:
    # An environment of a Worker has its name behind that of the Worker.
    return worker == name or worker.startswith(f"{name}-")


def stage(name: str) -> str:
    """Which environment a Worker is: what its name ends with, or else what everybody uses."""
    last = name.rpartition("-")[2]
    return last if last in _STAGES else "production"


def _worker(told: Mapping[str, Any], account: str) -> Worker:
    domains = (told.get("references") or {}).get("domains") or ()
    return Worker(
        name=told["name"],
        at=told["deployed_on"],
        id=told.get("id", ""),
        account=account,
        domains=tuple(each["hostname"] for each in domains),
    )


def ask(*words: str, account: str = "", zone: str = "") -> Any:
    """What `cf` answers to a question. Only questions are put to it, nothing is changed."""
    return json.loads(said(*words, account=account, zone=zone))


def said(*words: str, account: str = "", zone: str = "") -> str:
    own = {"CLOUDFLARE_ACCOUNT_ID": account, "CLOUDFLARE_ZONE_ID": zone}
    result = run(
        ["cf", *words, "--quiet"],
        cwd=Path.home(),
        timeout=_PATIENCE,
        env=environment() | {name: value for name, value in own.items() if value},
    )
    if result.ok:
        return result.stdout
    told = f"{result.stderr}\n{result.stdout}"
    status, words_of = _STATUS.search(told), _SAID.search(told)
    # Without the frame that `cf` draws around what the service said.
    why = words_of[1] if words_of else result.tail(200) or f"cf ended with {result.code}"
    if status and status[1] in ("401", "403"):
        raise Refused(why)
    raise RuntimeError(why)


def rows(query: str, account: str, since: dt.datetime, until: dt.datetime) -> list[dict[str, Any]]:
    """What the figures say. `query` is made of words of our own files only."""
    words = ("sql", "query", query, "--scope-account", account)
    words += ("--time-since", utc(since), "--time-until", utc(until))
    try:
        return ask(*words, account=account)["data"]
    except Refused:
        raise
    except RuntimeError:
        # Now and then it cannot be worked out the first time.
        return ask(*words, account=account)["data"]


def utc(at: dt.datetime) -> str:
    return at.astimezone(dt.UTC).strftime("%Y-%m-%dT%H:%M:%SZ")
