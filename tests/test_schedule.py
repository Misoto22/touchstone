"""What is due when: month ends, leap days, weekdays, and the nights on which clocks are changed."""

import datetime as dt
from itertools import pairwise
from zoneinfo import ZoneInfo

import pytest
from pydantic import ValidationError

from touchstone.control import schedule
from touchstone.control.schedule import When

#: There the clocks go from 2:00 to 3:00 on 4 October 2026, and from 3:00 to 2:00 on 4 April 2027.
SYDNEY = ZoneInfo("Australia/Sydney")
PERTH = ZoneInfo("Australia/Perth")


def cron(text):
    return When(kind="cron", cron=text)


def due(when, begin, count, zone=PERTH):
    """The next times after one that the clock shows, as it shows them."""
    moment, found = dt.datetime.fromisoformat(begin).replace(tzinfo=zone), []
    for _ in range(count):
        moment = when.after(moment, zone)
        found.append(f"{moment.astimezone(zone):%m-%d %H:%M}")
    return found


@pytest.mark.parametrize(
    ("when", "begin", "expected"),
    [
        (When(kind="hourly", minute=20), "2027-01-01T22:20", ["01-01 23:20", "01-02 00:20"]),
        (When(kind="daily", hour=9), "2026-12-31T08:59", ["12-31 09:00", "01-01 09:00"]),
        # Friday, and then not before Monday.
        (When(kind="weekdays", hour=9), "2027-01-01T00:00", ["01-01 09:00", "01-04 09:00"]),
        (When(kind="weekly", hour=9, day=7), "2027-01-01T00:00", ["01-03 09:00", "01-10 09:00"]),
        (cron("30 8 31 * *"), "2027-01-31T08:30", ["03-31 08:30", "05-31 08:30"]),
        (cron("0 0 1 * *"), "2027-01-31T12:00", ["02-01 00:00", "03-01 00:00"]),
        (cron("0 9 29 2 *"), "2026-03-01T00:00", ["02-29 09:00"]),
        (cron("*/20 8-9 * * mon-fri"), "2027-01-01T09:20", ["01-01 09:40", "01-04 08:00"]),
        (cron("0 7 * jan 7"), "2027-01-01T00:00", ["01-03 07:00", "01-10 07:00"]),
        # With both, one of them is enough.
        (cron("0 9 13 * 5"), "2027-01-08T10:00", ["01-13 09:00", "01-15 09:00"]),
        (cron("0 9 */2 * 1"), "2027-01-01T10:00", ["01-11 09:00", "01-25 09:00"]),
        (cron("15 22/1 * * *"), "2027-01-01T00:00", ["01-01 22:15", "01-01 23:15"]),
    ],
)
def test_the_next_times(when, begin, expected):
    assert due(when, begin, len(expected)) == expected


def test_a_century_without_a_leap_day():
    found = cron("0 9 29 2 *").after(dt.datetime(2096, 3, 1, tzinfo=dt.UTC), PERTH)
    assert found.year == 2104


def test_an_hour_that_is_left_out_comes_later_and_once():
    night = When(kind="daily", hour=2, minute=30)
    assert due(night, "2026-10-03T00:00", 3, SYDNEY) == [
        "10-03 02:30",
        "10-04 03:30",
        "10-05 02:30",
    ]
    assert due(cron("30 2,3 * * *"), "2026-10-03T12:00", 2, SYDNEY) == [
        "10-04 03:30",
        "10-05 02:30",
    ]


def test_an_hour_that_is_shown_twice_counts_once():
    night = When(kind="daily", hour=2, minute=30)
    assert due(night, "2027-04-03T12:00", 2, SYDNEY) == ["04-04 02:30", "04-05 02:30"]
    # And the first time it is shown, rather than the second.
    first = night.after(dt.datetime(2027, 4, 3, 12, tzinfo=dt.UTC), SYDNEY)
    assert first == dt.datetime(2027, 4, 3, 15, 30, tzinfo=dt.UTC)


@pytest.mark.parametrize("day", [dt.datetime(2026, 10, 3, 12), dt.datetime(2027, 4, 3, 12)])
def test_every_hour_is_every_hour_that_passes(day):
    when, moments = When(kind="hourly"), [day.replace(tzinfo=dt.UTC)]
    for _ in range(24):
        moments.append(when.after(moments[-1], SYDNEY))
    assert {b - a for a, b in pairwise(moments)} == {dt.timedelta(hours=1)}


def test_nine_stays_nine():
    when = When(kind="daily", hour=9)
    assert {each[-5:] for each in due(when, "2026-09-01T00:00", 300, SYDNEY)} == {"09:00"}


def test_the_last_time_that_was_missed():
    when = When(kind="weekdays", hour=9)
    friday = dt.datetime(2027, 1, 1, 9, tzinfo=PERTH)
    sunday = dt.datetime(2027, 1, 3, 20, tzinfo=PERTH)
    assert when.latest(friday - dt.timedelta(days=20), sunday, PERTH) == friday
    assert when.latest(friday, sunday, PERTH) is None
    assert when.latest(friday - dt.timedelta(seconds=1), friday, PERTH) == friday
    # The clock was put back.
    assert when.latest(sunday, friday, PERTH) is None


def test_looking_back_finds_what_looking_ahead_did():
    for when in (When(kind="hourly", minute=30), When(kind="daily", hour=2, minute=30)):
        moment = dt.datetime(2027, 4, 2, tzinfo=dt.UTC)
        for _ in range(60):
            following = when.after(moment, SYDNEY)
            assert when.latest(moment, following, SYDNEY) == following
            moment = following


@pytest.mark.parametrize(
    "text",
    [
        *("", "* * * *", "* * * * *", "*/4 * * * *", "0,58 * * * *", "60 * * * *", "0 24 * * *"),
        *("0 9 0 * *", "0 9 31 2,4 *", "0 9 * * 8", "0 9 * foo *", "0 9-8 * * *", "0 */0 * * *"),
        *("0 *-3 * * *", "0 9 * * 1;ls", "0 ٩ * * *"),
    ],
)
def test_what_never_comes_or_too_often_is_refused(text):
    with pytest.raises(ValidationError):
        cron(text)


def test_close_times_that_do_not_follow_each_other_are_fine():
    assert due(cron("0,58 9 * * *"), "2027-01-01T00:00", 2) == ["01-01 09:00", "01-01 09:58"]


def test_the_zone_of_this_machine(monkeypatch):
    monkeypatch.setenv("TZ", "Australia/Sydney")
    assert schedule.here().key == "Australia/Sydney"
    monkeypatch.setenv("TZ", "No/Where")
    assert schedule.here().key
