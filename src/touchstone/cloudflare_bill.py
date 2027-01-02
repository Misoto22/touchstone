"""What is used at Cloudflare in this billing period, what is included, and about what it costs.

Cloudflare gives its own figure only to a key that may read bills, and a login of `cf` may not. So
the amounts used are read, and the public prices applied to them. The invoice has the last word.
"""

import datetime as dt
import math
import re
from collections.abc import Iterable, Mapping
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from typing import Any

from touchstone import cloudflare
from touchstone.cloudflare_stores import LISTS, Named, Store, stores
from touchstone.kept import Answer, Kept
from touchstone.lately import Lately
from touchstone.records import Record

_FRESH = 900
_GB, _GIB = 1e9, 1024**3
_MILLION = 1e6
_ID = re.compile(r"[0-9a-f]{8}-?([0-9a-f]{4}-?){3}[0-9a-f]{12}$")
_HOUR = 3600
#: Counted like the bill. The queries by themselves are only samples.
_D1 = "events.d1BackendRequest"
#: What stored data cost for those who came before 2027, until the second day.
_OLD_STORAGE, _OLD_UNTIL = 0.015, "2027-03-15"


@dataclass(frozen=True, slots=True)
class _Meter:
    id: str
    product: str
    unit: str
    #: `part`, `amount` and the table. Amounts are already corrected for sampling by Cloudflare.
    part: str
    amount: str
    table: str
    where: str = ""
    #: Each month, or each day where `daily`.
    included: float = 0
    #: In dollars for each `step`, which is begun as a whole. None: it is not known what it costs.
    price: float | None = None
    step: float = 1
    daily: bool = False
    #: Kept and not used up: the newest counts, and not the sum.
    is_stored: bool = False
    #: There are figures of the whole period, so that a day without one is a day without use.
    is_whole: bool = False


#: The plan Workers Paid, and R2, Workers AI for everybody. Read on 2027-01-02 from
#: https://developers.cloudflare.com/workers/platform/pricing/, /r2/pricing/, /queues/,
#: /workers-ai/.
_METERS = (
    _Meter(
        *("workers-requests", "workers", "requests", "scriptName", "count()"),
        *("events.workersInvocations",),
        included=10 * _MILLION,
        price=0.30,
        step=_MILLION,
    ),
    _Meter(
        *("workers-cpu", "workers", "ms", "scriptName", "sum(cpuTimeUs)/1000"),
        *("events.workersInvocations",),
        included=30 * _MILLION,
        price=0.02,
        step=_MILLION,
    ),
    _Meter(
        *("objects-requests", "durable-objects", "requests", "namespaceId", "count()"),
        *("events.durableObjectsInvocations",),
        included=_MILLION,
        price=0.15,
        step=_MILLION,
    ),
    _Meter(
        *("containers-memory", "containers", "GiB-hours", "applicationId"),
        f"sum(allocatedMemoryBytes*wallTimeSeconds)/{_GIB}/{_HOUR}",
        "events.containerMetrics",
        included=25,
        price=0.0000025 * _HOUR,
    ),
    _Meter(
        *("containers-cpu", "containers", "vCPU-minutes", "applicationId"),
        *("sum(cpuTimeSeconds)/60", "events.containerMetrics"),
        included=375,
        price=0.00002 * 60,
    ),
    _Meter(
        *("containers-disk", "containers", "GB-hours", "applicationId"),
        f"sum(diskAvailableBytes*wallTimeSeconds)/{_GB:.0f}/{_HOUR}",
        "events.containerMetrics",
        included=200,
        price=0.00000007 * _HOUR,
    ),
    _Meter(
        *("d1-read", "d1", "rows", "databaseId", "sum(rowsRead)", _D1),
        included=25_000 * _MILLION,
        price=0.001,
        step=_MILLION,
        is_whole=True,
    ),
    _Meter(
        *("d1-written", "d1", "rows", "databaseId", "sum(rowsWritten)", _D1),
        included=50 * _MILLION,
        price=1.0,
        step=_MILLION,
        is_whole=True,
    ),
    _Meter(
        *("d1-stored", "d1", "bytes", "databaseId", "max(databaseSizeBytes)", "states.d1Storage"),
        included=5 * _GB,
        price=0.75,
        step=_GB,
        is_stored=True,
    ),
    _Meter(
        *("kv-read", "kv", "requests", "namespaceId", "count()", "events.kvRequests"),
        where="actionType = 'read'",
        included=10 * _MILLION,
        price=0.50,
        step=_MILLION,
    ),
    _Meter(
        *("kv-written", "kv", "requests", "namespaceId", "count()", "events.kvRequests"),
        where="actionType = 'write'",
        included=_MILLION,
        price=5.0,
        step=_MILLION,
    ),
    _Meter(
        *("kv-stored", "kv", "bytes", "namespaceId", "max(storedBytes)", "states.kvStorage"),
        included=_GB,
        price=0.50,
        step=_GB,
        is_stored=True,
    ),
    _Meter(
        *("r2-stored", "r2", "bytes", "bucketName"),
        *("max(payloadSizeBytes)", "states.r2CombinedStorage"),
        included=10 * _GB,
        price=0.0185,
        step=_GB,
        is_stored=True,
    ),
    # Writing costs more than reading, and which it was is not told.
    _Meter(
        *("r2-operations", "r2", "requests", "bucketName", "count()"),
        *("events.r2CombinedOperations",),
    ),
    _Meter(
        *("queues", "queues", "requests", "queueId", "sum(numBillableOperations)"),
        *("events.queuesMessages",),
        included=_MILLION,
        price=0.40,
        step=_MILLION,
    ),
    _Meter(
        *("ai", "workers-ai", "neurons", "modelId", "sum(neurons)", "events.aiInference"),
        included=10_000,
        price=0.011,
        step=1000,
        daily=True,
    ),
)


class Plan(Record):
    """Something that is paid for at a fixed price."""

    name: str
    #: The domain it is for. Empty: the whole account.
    domain: str = ""
    price: float
    currency: str
    #: `monthly`, `yearly` or what Cloudflare calls it.
    every: str
    renews: str | None = None
    ends: bool = False


class Part(Record):
    #: As the figures know it, which for a Worker and a bucket is its name.
    id: str
    #: Empty: it is not there any more, and only its number is left.
    name: str
    used: float
    #: In dollars, of what the whole costs by the end of the period.
    cost: float = 0


class Day(Record):
    day: str
    used: float
    #: In dollars. The first days of a period are mostly within what is included.
    cost: float = 0


class Meter(Record):
    id: str
    product: str
    unit: str
    used: float
    #: What it comes to by the end of the period if it goes on like this.
    expected: float
    included: float
    #: The included amount is for each day.
    daily: bool
    #: In dollars, above what is included, by the end of the period. None: nobody can say.
    cost: float | None
    #: The same, but only for what was used already.
    spent: float = 0
    #: When the included amount is used up, where that is before the period ends.
    passes: str | None = None
    #: The first day there are figures of, where that is later than the period began.
    since: str | None = None
    parts: tuple[Part, ...] = ()
    days: tuple[Day, ...] = ()


class Past(Record):
    """What a period came to that is over, as it was worked out last."""

    begins: str
    ends: str
    total: float


class Bill(Record):
    #: Cloudflare's number of the account, and its name.
    id: str
    account: str
    begins: str
    ends: str
    #: What this period comes to, what of it is above the plans, and how far it is by now. What is
    #: paid by the year is not in it.
    total: float
    extra: float
    spent: float
    before: Past | None = None
    plans: tuple[Plan, ...]
    meters: tuple[Meter, ...]
    #: Meters that could not be read this time.
    unread: tuple[str, ...] = ()
    #: And those that the login may not read.
    withheld: tuple[str, ...] = ()
    stores: tuple[Store, ...] = ()


class Bills:
    """One for each account of the login. Nothing where the owner has not switched it on."""

    def __init__(self, *, is_on: bool) -> None:
        self._is_on = is_on
        self._last: tuple[Bill, ...] = ()
        self._kept = Kept(
            lambda _: self._read(),
            fresh=_FRESH,
            at_once=1,
            kind=tuple[Bill, ...],
        )

    def keep_in(self, lately: Lately) -> None:
        lately.add("bills", self._kept)
        # Without asking for anything: this is only what was known at the last stop.
        self._last = self._kept.known("bills").value or ()

    def told(self) -> Answer[tuple[Bill, ...]]:
        return self._kept.of("bills") if self._is_on else Answer()

    def _read(self) -> tuple[Bill, ...]:
        # Cloudflare forgets what is older than a month, so the last look at a period is kept.
        known = {each.account: each for each in self._last}
        found = tuple(
            _after(known.get(each.account), each) for each in read(dt.datetime.now(dt.UTC))
        )
        self._last = found
        return found


def _after(before: Bill | None, now: Bill) -> Bill:
    if before is None:
        return now
    if before.begins == now.begins:
        return now.model_copy(update={"before": before.before})
    past = Past(begins=before.begins, ends=before.ends, total=before.total)
    return now.model_copy(update={"before": past})


def read(now: dt.datetime) -> tuple[Bill, ...]:
    return tuple(
        _bill(each["id"], each.get("name", ""), now) for each in cloudflare.ask("accounts", "list")
    )


def _bill(account: str, name: str, now: dt.datetime) -> Bill:
    bought = cloudflare.ask("accounts", "subscriptions", "get", account=account)
    begins, ends = _period(bought, now)
    since = max(begins, now - cloudflare.MOST)
    with ThreadPoolExecutor(max_workers=4) as pool:
        asked = [
            pool.submit(cloudflare.rows, _query(each), account, since, now) for each in _METERS
        ]
        lists = pool.submit(_lists, account)
        rows: dict[str, list[dict[str, Any]]] = {}
        unread, withheld = [], []
        for meter, answer in zip(_METERS, asked, strict=True):
            try:
                rows[meter.id] = answer.result()
            except cloudflare.Refused:
                withheld.append(meter.id)
            except RuntimeError, ValueError:
                unread.append(meter.id)
        known = lists.result()
    names = {each.id: each.name for each in known if each.name}
    meters = tuple(
        measure(_priced(meter, bought, ends), rows[meter.id], names, begins, ends, now)
        for meter in _METERS
        if rows.get(meter.id)
    )
    plans = tuple(_plan(each) for each in bought if each.get("price"))
    monthly = sum(each.price for each in plans if each.every == "monthly")
    extra = sum(each.cost or 0 for each in meters)
    return Bill(
        id=account,
        account=name,
        begins=begins.isoformat(),
        ends=ends.isoformat(),
        total=round(monthly + extra, 2),
        extra=round(extra, 2),
        spent=round(monthly + sum(each.spent for each in meters), 2),
        plans=plans,
        meters=meters,
        unread=tuple(unread),
        withheld=tuple(withheld),
        stores=stores(
            known,
            {each.id: {part.id: (part.used, part.cost) for part in each.parts} for each in meters},
            {
                each.id: _sizes(rows[each.id])
                for each in _METERS
                if each.is_stored and each.id in rows
            },
        ),
    )


def measure(
    meter: _Meter,
    rows: Iterable[Mapping[str, Any]],
    names: Mapping[str, str],
    begins: dt.datetime,
    ends: dt.datetime,
    now: dt.datetime,
) -> Meter:
    """From `day`, `part` and `amount` in rows to what was used and what that costs."""
    days: dict[str, float] = {}
    parts: dict[str, dict[str, float]] = {}
    for row in rows:
        day, part, amount = str(row["day"])[:10], str(row["part"]), float(row["amount"] or 0)
        days[day] = days.get(day, 0) + amount
        parts.setdefault(part, {})[day] = amount
    first, newest = min(days), max(days)
    # Without a gap after it, what is missing before the first day was not counted, rather than not
    # used: Cloudflare keeps some figures for less than a period.
    span = (dt.date.fromisoformat(newest) - dt.date.fromisoformat(first)).days + 1
    is_late = first > begins.date().isoformat() and len(days) == span > 1
    is_late = is_late and not (meter.is_stored or meter.is_whole)
    if meter.is_stored:
        # The last day is not over, and some may not have been measured on it yet.
        sums = {part: each[max(each)] for part, each in parts.items() if _is_near(each, newest)}
        used = expected = sum(sums.values())
        passes = None
    else:
        sums = {part: sum(each.values()) for part, each in parts.items()}
        used = sum(days.values())
        seen = dt.datetime.fromisoformat(first).replace(tzinfo=dt.UTC) if is_late else begins
        passed = max((now - seen) / dt.timedelta(days=1), 1)
        expected = max(used, used / passed * ((ends - begins) / dt.timedelta(days=1)))
        # If it goes on like this, and where the whole of it counts and not each day.
        will_pass = meter.price and not meter.daily and used <= meter.included < expected
        passes = (
            now + (ends - now) * ((meter.included - used) / (expected - used))
            if will_pass
            else None
        )
    cost, spent = None, 0.0
    if meter.price is not None:
        # Each day has its own allowance, so the days are not added up first.
        above = [max(each - meter.included, 0) for each in days.values()]
        cost = _paid(meter, sum(above) if meter.daily else max(expected - meter.included, 0))
        over = (now - begins) / (ends - begins)
        spent = (
            # What is kept costs for as long as it is kept.
            cost * min(over, 1)
            if meter.is_stored
            else cost
            if meter.daily
            else _paid(meter, max(used - meter.included, 0))
        )
    whole = sum(sums.values())
    return Meter(
        id=meter.id,
        product=meter.product,
        unit=meter.unit,
        used=used,
        expected=expected,
        included=meter.included,
        daily=meter.daily,
        cost=cost,
        spent=round(spent, 2),
        passes=passes.isoformat(timespec="seconds") if passes else None,
        since=first if is_late else None,
        parts=tuple(
            Part(
                id=part,
                name=names.get(part) or ("" if _ID.match(part) else part),
                used=amount,
                cost=(cost or 0) * amount / whole,
            )
            for part, amount in sorted(sums.items(), key=lambda each: -each[1])
            if amount
        ),
        days=tuple(_by_day(meter, days, (ends - begins).days)) if len(days) > 1 else (),
    )


def _sizes(rows: Iterable[Mapping[str, Any]]) -> dict[str, tuple[float, ...]]:
    found: dict[str, list[float]] = {}
    for row in sorted(rows, key=lambda each: str(each["day"])):
        found.setdefault(str(row["part"]), []).append(float(row["amount"] or 0))
    return {part: tuple(each) for part, each in found.items()}


def _paid(meter: _Meter, above: float) -> float:
    return round(math.ceil(above / meter.step) * (meter.price or 0), 2)


def _by_day(meter: _Meter, days: Mapping[str, float], length: int) -> Iterable[Day]:
    """What each day cost: nothing until the included amount is used up, and then all of it."""
    each_costs, so_far = (meter.price or 0) / meter.step, 0.0
    for day in sorted(days):
        used, before = days[day], so_far
        so_far += used
        if meter.is_stored:
            above = max(used - meter.included, 0) / max(length, 1)
        elif meter.daily:
            above = max(used - meter.included, 0)
        else:
            above = max(so_far - meter.included, 0) - max(before - meter.included, 0)
        yield Day(day=day, used=used, cost=above * each_costs)


def _is_near(each: Mapping[str, float], newest: str) -> bool:
    """One that was deleted has no newer measure."""
    return dt.date.fromisoformat(newest) - dt.date.fromisoformat(max(each)) <= dt.timedelta(days=1)


def _period(
    bought: Iterable[Mapping[str, Any]], now: dt.datetime
) -> tuple[dt.datetime, dt.datetime]:
    """That of what is paid by the month. Otherwise the month of the calendar."""
    for each in bought:
        start, end = each.get("current_period_start"), each.get("current_period_end")
        if each.get("frequency") == "monthly" and start and end:
            return dt.datetime.fromisoformat(start), dt.datetime.fromisoformat(end)
    first = now.replace(day=1, hour=0, minute=0, second=0, microsecond=0)
    return first, (first + dt.timedelta(days=32)).replace(day=1)


def _priced(meter: _Meter, bought: Iterable[Mapping[str, Any]], ends: dt.datetime) -> _Meter:
    if meter.id != "r2-stored" or ends.date().isoformat() > _OLD_UNTIL:
        return meter
    since = [each.get("created_date", "") for each in bought if _plan_id(each) == "r2_paid"]
    if not any(each and each < "2027" for each in since):
        return meter
    return _Meter(
        **{name: getattr(meter, name) for name in meter.__slots__} | {"price": _OLD_STORAGE}
    )


def _plan_id(bought: Mapping[str, Any]) -> str:
    return (bought.get("rate_plan") or {}).get("id", "")


def _plan(bought: Mapping[str, Any]) -> Plan:
    return Plan(
        name=(bought.get("rate_plan") or {}).get("public_name", ""),
        domain=(bought.get("zone") or {}).get("name") or "",
        price=bought["price"],
        currency=bought.get("currency") or "USD",
        every=bought.get("frequency") or "",
        renews=bought.get("current_period_end"),
        ends=bool(bought.get("cancel_at_period_end")),
    )


def _query(meter: _Meter) -> str:
    where = f" WHERE {meter.where}" if meter.where else ""
    return (
        f"SELECT toStartOfDay({_clock(meter)}) AS day, {meter.part} AS part, "
        f"{meter.amount} AS amount FROM {meter.table}{where} GROUP BY day, part LIMIT 10000"
    )


def _clock(meter: _Meter) -> str:
    return "usageReportTimestamp" if meter.table == "states.r2CombinedStorage" else "timestamp"


def _lists(account: str) -> tuple[Named, ...]:
    """What the owner calls those that the figures know only by a number."""
    found: list[Named] = []
    for kind, (words, made) in LISTS.items():
        try:
            told = cloudflare.ask(*words, account=account)
            found += [made(kind, each) for each in (told["buckets"] if kind == "r2" else told)]
        except RuntimeError, ValueError, KeyError:
            # The number is shown then.
            continue
    return tuple(found)
