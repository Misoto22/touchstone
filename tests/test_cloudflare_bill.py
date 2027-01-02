"""What is used at Cloudflare and about what it costs, from what `cf` answers."""

import datetime as dt
import json

import pytest

from touchstone import cloudflare
from touchstone.cloudflare_bill import Bills, read
from touchstone.command import Result

NOW = dt.datetime(2027, 1, 2, tzinfo=dt.UTC)
_ID = "9d54bc55-f15b-4314-9e36-109a4aaa5956"
_PERIOD = {
    "frequency": "monthly",
    "currency": "USD",
    "current_period_start": "2026-12-03T00:00:00Z",
    "current_period_end": "2027-01-03T00:00:00Z",
}
_BOUGHT = [
    _PERIOD | {"rate_plan": {"id": "workers_paid", "public_name": "Workers Paid"}, "price": 5},
    _PERIOD
    | {"rate_plan": {"id": "r2_paid", "public_name": "R2 Paid"}, "price": 0}
    | {"created_date": "2026-05-02T00:00:00Z"},
    {"rate_plan": {"id": "pro", "public_name": "Pro"}, "price": 240, "frequency": "yearly"}
    | {"zone": {"name": "harbour.example"}, "current_period_end": "2027-11-13T00:00:00Z"},
]


def _days(first, count, part, amount):
    start = dt.date.fromisoformat(first)
    days = [(start + dt.timedelta(days=each)).isoformat() for each in range(count)]
    return [{"day": f"{day} 00:00:00", "part": part, "amount": amount} for day in days]


@pytest.fixture
def answers(monkeypatch):
    """What `cf` says to each question. Tables that are not in it have nothing."""
    tables, asked = {}, []
    lists = {
        "accounts list": [{"id": "a1", "name": "Harbour"}],
        "accounts subscriptions get": _BOUGHT,
        "d1 list": [{"uuid": _ID, "name": "orders"}],
        "kv namespaces list": [],
        "containers applications list": [],
        "r2 buckets list": {"buckets": [{"name": "backups"}, {"name": "empty"}]},
        "durable-objects namespaces list": [
            {"id": "n1", "name": "web_Room", "class": "Room", "script": "web"}
        ],
        "queues list": [
            {"queue_id": "q1", "queue_name": "mail", "consumers": [{"script": "sender"}]}
        ],
    }

    def run(argv, **_):
        words = " ".join(argv[1:])
        asked.append(words)
        if argv[1] == "sql":
            found = next((rows for part, rows in tables.items() if part in argv[3]), [])
            if isinstance(found, int):
                return Result(1, "", f'│ Status code: {found}\n│ Body: "not now"\n└')
            return Result(0, json.dumps({"data": found}), "")
        return Result(0, json.dumps(next(v for k, v in lists.items() if words.startswith(k))), "")

    monkeypatch.setattr(cloudflare, "run", run)
    return tables, asked


def _meter(bill, name):
    return next(each for each in bill.meters if each.id == name)


def test_what_is_above_the_allowance_is_paid_for_by_the_end_of_the_period(answers):
    tables, _ = answers
    tables["sum(cpuTimeUs)"] = _days("2026-12-03", 30, "web", 2e6)
    [bill] = read(NOW)
    meter = _meter(bill, "workers-cpu")
    # 60 million in 30 days are 62 in 31: 32 above the 30 that are included, at 2 cents each.
    assert (meter.used, meter.expected, meter.cost) == (60e6, 62e6, 0.64)
    assert meter.since is None and len(meter.days) == 30
    # Until now it is 30 above, and it costs nothing before the 15 days that are included.
    assert meter.spent == 0.6
    assert [round(each.cost, 2) for each in meter.days[13:17]] == [0, 0, 0.04, 0.04]
    assert [(each.id, each.cost) for each in meter.parts] == [("web", 0.64)]
    assert (bill.total, bill.extra, bill.spent) == (5.64, 0.64, 5.6)


def test_it_is_said_when_what_is_included_will_be_used_up(answers):
    tables, _ = answers
    tables["events.workersInvocations"] = _days("2026-12-03", 30, "web", 330_000)
    [bill] = read(NOW)
    meter = _meter(bill, "workers-requests")
    # 9.9 million by now, 0.33 a day: the last 0.1 of 10 are gone within the eighth hour.
    assert meter.used == 9.9e6 and meter.spent == 0 and meter.cost == 0.3
    assert meter.passes == "2027-01-02T07:16:21+00:00"


def test_what_a_period_came_to_is_kept_for_the_next(answers, monkeypatch):
    tables, _ = answers
    tables["sum(cpuTimeUs)"] = _days("2026-12-03", 30, "web", 2e6)
    bills, now = Bills(is_on=True), [NOW]

    class Clock(dt.datetime):
        @classmethod
        def now(cls, _=None):
            return now[0]

    monkeypatch.setattr("touchstone.cloudflare_bill.dt.datetime", Clock)
    assert bills._read()[0].before is None
    now[0] = NOW + dt.timedelta(days=3)
    later = {
        "current_period_start": "2027-01-03T00:00:00Z",
        "current_period_end": "2027-02-03T00:00:00Z",
    }
    for each in _BOUGHT[:2]:
        for name, value in later.items():
            monkeypatch.setitem(each, name, value)
    for _ in range(2):
        [bill] = bills._read()
        assert (bill.before.total, bill.before.begins[:10]) == (5.64, "2026-12-03")


def test_what_is_stored_counts_as_it_is_now(answers):
    tables, _ = answers
    tables["states.r2CombinedStorage"] = [
        *_days("2026-12-03", 31, "backups", 50e9),
        *_days("2026-12-03", 4, "deleted", 900e9),
        *_days("2026-12-03", 30, "pictures", 5.5e9),
    ]
    [bill] = read(NOW)
    meter = _meter(bill, "r2-stored")
    assert meter.used == meter.expected == 55.5e9
    # Somebody who came before 2027 still has the old price.
    assert meter.cost == round(46 * 0.015, 2)
    assert [each.name for each in meter.parts] == ["backups", "pictures"]
    # It was kept for 30 of 31 days.
    assert meter.spent == round(meter.cost * 30 / 31, 2)
    full, empty = (each for each in bill.stores if each.kind == "r2")
    assert (full.size, len(full.sizes), round(full.cost, 2)) == (50e9, 31, 0.62)
    assert (empty.name, empty.size, empty.cost) == ("empty", None, 0)


def test_plans_names_and_what_was_not_read(answers):
    tables, asked = answers
    tables["events.workersInvocations"] = 503
    tables["events.kvRequests"] = 403
    tables["rowsRead"] = _days("2026-12-20", 1, _ID, 3e9)
    tables["rowsWritten"] = _days("2026-12-20", 1, _ID, 31e6)
    tables["durableObjectsInvocations"] = _days("2026-12-20", 1, "n1", 9)
    tables["events.containerMetrics"] = _days("2026-12-03", 2, _ID.replace("9", "8"), 1)
    tables["events.r2CombinedOperations"] = _days("2026-12-03", 2, "backups", 10)
    [bill] = read(NOW)
    assert [(each.name, each.domain, each.every) for each in bill.plans] == [
        ("Workers Paid", "", "monthly"),
        ("Pro", "harbour.example", "yearly"),
    ]
    assert bill.unread == ("workers-requests", "workers-cpu")
    assert bill.withheld == ("kv-read", "kv-written")
    assert _meter(bill, "d1-read").parts[0].name == "orders"
    known = {each.kind: each for each in bill.stores}
    assert (known["d1"].reads, known["d1"].writes) == (3e9, 31e6)
    assert (known["objects"].name, known["objects"].users, known["objects"].operations) == (
        *("Room", ("web",)),
        9,
    )
    assert (known["queue"].name, known["queue"].users) == ("mail", ("sender",))
    assert _meter(bill, "d1-read").days == ()
    assert _meter(bill, "containers-cpu").parts[0].name == ""
    assert _meter(bill, "r2-operations").cost is None
    # Nothing but questions.
    verbs = {" ".join(each.split(" SELECT ")[0].split()[:3]) for each in asked}
    assert verbs <= {
        "accounts list --quiet",
        "accounts subscriptions get",
        "sql query",
        "r2 buckets list",
        "durable-objects namespaces list",
        "queues list --quiet",
        "d1 list --quiet",
        "kv namespaces list",
        "containers applications list",
    }


def test_nothing_is_asked_where_it_is_off(answers):
    assert Bills(is_on=False).told().value is None
    assert not answers[1]
