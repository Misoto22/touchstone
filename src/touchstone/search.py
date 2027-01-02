"""How people find the websites: in Google's results, and in what its AI answers from.

Search Console says it. `gcloud` makes a token from the service account in the file that
`machines.toml` names, which may only read, so its key is never seen here.
"""

import datetime as dt
import json
import threading
import time
import urllib.error
import urllib.request
from collections.abc import Iterable, Mapping
from pathlib import Path
from typing import Any, Literal
from urllib.parse import quote, urlsplit

from touchstone.command import environment, run
from touchstone.kept import Kept
from touchstone.lately import Lately
from touchstone.readable import Readable, look
from touchstone.records import Record

Access = Literal["ready", "off", "absent", "refused"]
_API = "https://www.googleapis.com/webmasters/v3/sites"
_MAY = "https://www.googleapis.com/auth/webmasters.readonly"
#: Days in one period, and for how many back its numbers are not final yet.
_DAYS, _LAG = 28, 2
#: Seconds. Google counts once a day.
_FRESH, _TOKEN, _PATIENCE = 6 * 3600, 3000, 30
_ROWS = 10
#: Where a homepage may point without being a website of the owner.
_OTHERS = ("github.com", "skills.sh", "pypi.org", "npmjs.com", "www.npmjs.com", "apps.apple.com")


type _Period = tuple[dt.date, dt.date]


def is_website(homepage: str) -> bool:
    """One of the owner, and not the page of a package."""
    address = urlsplit(homepage)
    return address.scheme == "https" and address.hostname not in (None, *_OTHERS)


class Count(Record):
    clicks: int = 0
    impressions: int = 0
    #: The place among the results, on average. AI answers have none.
    position: float | None = None


class Day(Record):
    day: str
    clicks: int
    impressions: int


class Top(Record):
    """A search or a page, with what it brought in this period and the one before."""

    name: str
    now: Count
    before: Count = Count()


class Seen(Record):
    """28 days, and the 28 before."""

    now: Count = Count()
    before: Count = Count()
    days: tuple[Day, ...] = ()
    pages: tuple[Top, ...] = ()
    searches: tuple[Top, ...] = ()


class Sitemap(Record):
    path: str
    errors: int = 0
    warnings: int = 0
    is_pending: bool = False
    read: str | None = None
    pages: int = 0


class Found(Record):
    """What Google knows of one property."""

    #: The newest day with numbers, on which both periods end.
    through: str | None = None
    results: Seen = Seen()
    answers: Seen = Seen()
    sitemaps: tuple[Sitemap, ...] = ()


class Google:
    """Questions to Search Console, with a token that is made anew before it ends."""

    def __init__(self, account: Path) -> None:
        self._account = account
        self._token, self._until = "", 0.0
        self._lock = threading.Lock()

    def properties(self) -> dict[str, str]:
        """By host. A whole domain counts more than one address of it."""
        found: dict[str, str] = {}
        for each in self._ask("").get("siteEntry", ()):
            name, may = each["siteUrl"], each["permissionLevel"]
            if may == "siteUnverifiedUser" or name.startswith("sc-creator-profile:"):
                continue
            is_domain = name.startswith("sc-domain:")
            host = name.removeprefix("sc-domain:") if is_domain else urlsplit(name).hostname or ""
            if is_domain or host not in found:
                found[host] = name
        return found

    def found(self, site: str) -> Found:
        today = dt.datetime.now(dt.UTC).date()
        last = today - dt.timedelta(days=_LAG)
        wide = (last - dt.timedelta(days=2 * _DAYS + 2), last)
        days = self._rows(site, wide, "date")
        if not days:
            return Found(sitemaps=self._sitemaps(site))
        through = dt.date.fromisoformat(days[-1]["keys"][0])
        now = (through - dt.timedelta(days=_DAYS - 1), through)
        before = (now[0] - dt.timedelta(days=_DAYS), now[0] - dt.timedelta(days=1))
        ai = self._rows(site, wide, "date", scope="generativeAi")
        return Found(
            through=through.isoformat(),
            results=_seen(days, now, before).model_copy(
                update={
                    "searches": self._top(site, now, before, "query"),
                    "pages": self._top(site, now, before, "page"),
                }
            ),
            answers=_seen(ai, now, before).model_copy(
                update={
                    "pages": self._top(site, now, before, "page", scope="generativeAi")
                    if ai
                    else ()
                }
            ),
            sitemaps=self._sitemaps(site),
        )

    def _top(
        self, site: str, now: _Period, before: _Period, what: str, **more: str
    ) -> tuple[Top, ...]:
        rows = self._rows(site, now, what, most=_ROWS, **more)
        # Wide, so that what is at the top now is in it wherever it was then.
        old = {each["keys"][0]: each for each in self._rows(site, before, what, **more)}
        return tuple(
            Top(
                name=each["keys"][0],
                now=_count([each]),
                before=_count([old[each["keys"][0]]] if each["keys"][0] in old else []),
            )
            for each in rows
        )

    def _rows(
        self, site: str, period: _Period, what: str, *, most: int = 1000, **more: str
    ) -> list[dict[str, Any]]:
        wish = {"startDate": str(period[0]), "endDate": str(period[1]), "dimensions": [what]}
        told = self._ask(
            f"/{quote(site, safe='')}/searchAnalytics/query", wish | {"rowLimit": most} | more
        )
        return told.get("rows", [])

    def _sitemaps(self, site: str) -> tuple[Sitemap, ...]:
        told = self._ask(f"/{quote(site, safe='')}/sitemaps")
        return tuple(
            Sitemap(
                path=each["path"],
                errors=int(each.get("errors", 0)),
                warnings=int(each.get("warnings", 0)),
                is_pending=each.get("isPending", False),
                read=each.get("lastDownloaded"),
                pages=sum(
                    int(one.get("submitted", 0))
                    for one in each.get("contents", ())
                    if one["type"] == "web"
                ),
            )
            for each in told.get("sitemap", ())
        )

    def _ask(self, path: str, body: Mapping[str, Any] | None = None) -> dict[str, Any]:
        asked = urllib.request.Request(
            _API + path,
            data=json.dumps(body).encode() if body else None,
            headers={
                "Authorization": f"Bearer {self._fresh_token()}",
                "Content-Type": "application/json",
            },
        )
        try:
            with urllib.request.urlopen(asked, timeout=_PATIENCE) as answer:
                return json.load(answer)
        except urllib.error.HTTPError as error:
            raise RuntimeError(f"Search Console answered {error.code}") from None

    def _fresh_token(self) -> str:
        with self._lock:
            if time.monotonic() > self._until:
                env = environment() | {"GOOGLE_APPLICATION_CREDENTIALS": str(self._account)}
                argv = ["gcloud", "auth", "application-default", "print-access-token"]
                result = run([*argv, f"--scopes={_MAY}"], cwd=Path.home(), timeout=60, env=env)
                if not result.ok:
                    # What it prints may hold a part of the key.
                    raise RuntimeError("gcloud made no token from the service account")
                self._token, self._until = result.stdout.strip(), time.monotonic() + _TOKEN
            return self._token


def _seen(days: Iterable[Mapping[str, Any]], now: _Period, before: _Period) -> Seen:
    by = {dt.date.fromisoformat(each["keys"][0]): each for each in days}

    def of(period: _Period) -> list[dt.date]:
        return [period[0] + dt.timedelta(days=each) for each in range(_DAYS)]

    return Seen(
        now=_count(by[day] for day in of(now) if day in by),
        before=_count(by[day] for day in of(before) if day in by),
        # A day without a row is one on which nobody saw it.
        days=tuple(
            Day(
                day=day.isoformat(),
                clicks=round(by[day]["clicks"]) if day in by else 0,
                impressions=round(by[day]["impressions"]) if day in by else 0,
            )
            for day in of(now)
        ),
    )


def _count(rows: Iterable[Mapping[str, Any]]) -> Count:
    rows = list(rows)
    shown = sum(each["impressions"] for each in rows)
    placed = [each for each in rows if "position" in each]
    weight = sum(each["impressions"] for each in placed)
    return Count(
        clicks=round(sum(each["clicks"] for each in rows)),
        impressions=round(shown),
        position=round(sum(each["position"] * each["impressions"] for each in placed) / weight, 1)
        if weight
        else None,
    )


class Sites:
    def __init__(self, account: Path | None) -> None:
        self._account = account.expanduser() if account else None
        google = Google(self._account) if self._account else None
        self._properties = Kept(
            lambda _: google.properties(), fresh=3600, at_once=1, kind=dict[str, str]
        )
        self._found = Kept(lambda site: google.found(site), fresh=_FRESH, at_once=3, kind=Found)
        self._readable = Kept(look, fresh=_FRESH, at_once=6, kind=Readable)

    def keep_in(self, lately: Lately) -> None:
        lately.add("search-properties", self._properties)
        lately.add("search-found", self._found)
        lately.add("search-readable", self._readable)

    def told(
        self, project_of: Mapping[str, str], homepages: Iterable[tuple[str, str]]
    ) -> dict[str, Any]:
        """`homepages` are the projects with the address of each of their websites."""
        hosts: dict[str, str] = {}
        for project, url in homepages:
            if is_website(url):
                hosts.setdefault(urlsplit(url).hostname or "", project)
        is_there = self._account is not None and self._account.exists()
        heard = self._properties.of("") if is_there else None
        properties = (heard.value or {}) if heard else {}
        for host in properties:
            # A domain is the website that is known under it, if there is one.
            if not any(_lies_in(each, host) for each in hosts):
                hosts[host] = ""
        sites = []
        for host, project in sorted(hosts.items()):
            project = project_of.get(host) or project
            if project != "-":
                sites.append({"host": host, "project": project} | self._site(host, properties))
        access: Access = "ready"
        if heard is None:
            access = "off" if self._account is None else "absent"
        elif heard.problem:
            access = "refused"
        return {"access": access, "sites": sites, "problem": heard.problem if heard else ""}

    def _site(self, host: str, properties: Mapping[str, str]) -> dict[str, Any]:
        readable = self._readable.of(host)
        # The narrowest property, so that one website is not counted as another.
        fit = max((each for each in properties if _lies_in(host, each)), key=len, default=None)
        found = self._found.of(properties[fit]) if fit else None
        return {
            "property": properties[fit] if fit else "",
            "readable": readable.value.model_dump(mode="json") if readable.value else None,
            "found": found.value.model_dump(mode="json") if found and found.value else None,
            "asked": found.asked if found else readable.asked,
            "problem": (found.problem if found else "") or readable.problem,
        }


def _lies_in(host: str, domain: str) -> bool:
    return host == domain or host.endswith("." + domain)
