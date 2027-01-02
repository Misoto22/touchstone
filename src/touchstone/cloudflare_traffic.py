"""What the Workers and sites at Cloudflare are asked and how they answer, by hour and by day."""

import datetime as dt
from collections.abc import Callable, Mapping
from concurrent.futures import ThreadPoolExecutor
from typing import Any

from touchstone import cloudflare
from touchstone.records import Record

#: A day, and the one before it.
HOURS = 24
#: Who went away before the answer was there is no failure of the Worker.
_ENDED = "'success', 'clientDisconnected', 'responseStreamDisconnected'"
_WORKERS = (
    "scriptName AS part, count() AS requests, "
    f"countIf(status NOT IN ({_ENDED}) OR httpResponseStatus >= 500) AS errors, "
    "quantileWeighted(0.5, cpuTimeUs, sampleInterval) AS middle, "
    "quantileWeighted(0.99, cpuTimeUs, sampleInterval) AS high "
    "FROM events.workersInvocations WHERE isPreview = 0"
)
#: What a Worker asks on the way is not a visitor. Nothing tells what came from the cache, but where
#: no origin was asked, the answer was made at Cloudflare.
_SITES = (
    "zoneTag AS part, count() AS requests, countIf(edgeResponseStatus >= 500) AS errors, "
    "countIf(originResponseStatus = 0) AS edge, sum(edgeResponseBytes) AS bytes, "
    "countIf(securityAction IN ('block', 'challenge', 'jschallenge', 'managed_challenge')) "
    "AS stopped FROM events.httpRequests WHERE requestSource = 'eyeball'"
)


class Point(Record):
    """An hour or a day."""

    at: str
    requests: float = 0
    errors: float = 0
    #: Microseconds of the processor that half of the requests stayed under, and 99 of 100.
    middle: float | None = None
    high: float | None = None
    #: Of a site: answered without its origin, in bytes, and stopped before they got in.
    edge: float = 0
    bytes: float = 0
    stopped: float = 0


class Traffic(Record):
    #: Two days of hours and a month of days, without gaps, the oldest first.
    hours: tuple[Point, ...] = ()
    days: tuple[Point, ...] = ()
    #: Of the last 24 hours as a whole, for these cannot be put together from the hours.
    middle: float | None = None
    high: float | None = None


class Seen(Record):
    """`None` where the login may not look."""

    workers: dict[str, Traffic] | None = None
    sites: dict[str, Traffic] | None = None


def read(now: dt.datetime) -> Seen:
    accounts = [each["id"] for each in cloudflare.ask("accounts", "list")]
    with ThreadPoolExecutor(max_workers=4) as pool:
        both = [pool.submit(_told, what, accounts, now) for what in (_WORKERS, _SITES)]
        workers, sites = (_allowed(each.result) for each in both)
    return Seen(
        workers=None
        if workers is None
        else {f"{account} {name}": told for (account, name), told in workers.items()},
        sites=None if sites is None else {zone: told for (_, zone), told in sites.items()},
    )


def _allowed[T](ask: Callable[[], T]) -> T | None:
    try:
        return ask()
    except cloudflare.Refused:
        return None


def _told(what: str, accounts: list[str], now: dt.datetime) -> dict[tuple[str, str], Traffic]:
    hour, day = now.replace(minute=0, second=0, microsecond=0), dt.timedelta(days=1)
    midnight = hour.replace(hour=0)
    hours = [hour - dt.timedelta(hours=each) for each in reversed(range(2 * HOURS))]
    days = [midnight - day * each for each in reversed(range(cloudflare.MOST.days))]
    found: dict[tuple[str, str], Traffic] = {}
    for account in accounts:
        with ThreadPoolExecutor(max_workers=3) as pool:
            by_hour = pool.submit(_rows, "toStartOfHour(timestamp)", what, account, hours[0], now)
            by_day = pool.submit(_rows, "toStartOfDay(timestamp)", what, account, days[0], now)
            whole = pool.submit(_rows, "", what, account, now - day, now)
            tables = (_by_part(by_hour.result()), _by_part(by_day.result()))
            sums = {row["part"]: row for row in whole.result()}
        for part in {*tables[0], *tables[1]}:
            own = sums.get(part, {})
            found[account, part] = Traffic(
                hours=_filled(tables[0].get(part, {}), hours),
                days=_filled(tables[1].get(part, {}), days),
                middle=own.get("middle"),
                high=own.get("high"),
            )
    return found


def _rows(
    clock: str, what: str, account: str, since: dt.datetime, until: dt.datetime
) -> list[dict[str, Any]]:
    begins, group = (f"{clock} AS at, ", "at, part") if clock else ("", "part")
    query = f"SELECT {begins}{what} GROUP BY {group} LIMIT 10000"
    return cloudflare.rows(query, account, since, until)


def _by_part(rows: list[dict[str, Any]]) -> dict[str, dict[str, Mapping[str, Any]]]:
    found: dict[str, dict[str, Mapping[str, Any]]] = {}
    for row in rows:
        found.setdefault(row["part"], {})[str(row["at"])[:13]] = row
    return found


def _filled(rows: Mapping[str, Mapping[str, Any]], times: list[dt.datetime]) -> tuple[Point, ...]:
    """Cloudflare leaves out the times at which nothing was."""
    return tuple(
        Point(
            at=cloudflare.utc(at),
            **{
                name: value
                for name, value in rows.get(at.strftime("%Y-%m-%d %H"), {}).items()
                if name in Point.model_fields and name != "at" and value is not None
            },
        )
        for at in times
    )
