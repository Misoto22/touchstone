"""When something is due, by the clock on the wall.

Nine in the morning is nine before and after the clocks are changed. A time that the clocks leave
out comes as much later as they were moved, and one that they show twice counts once. What is due
in every hour comes in every hour that passes, so the hour that is shown twice has it twice.
"""

import datetime as dt
import os
import re
from collections.abc import Iterator
from functools import cached_property
from pathlib import Path
from typing import Annotated, Literal, NamedTuple
from zoneinfo import ZoneInfo

from pydantic import Field, StringConstraints, model_validator

from touchstone.records import Record

_MONTHS = ("jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec")
_DAYS = ("sun", "mon", "tue", "wed", "thu", "fri", "sat")
#: The five parts of a cron expression: the least, the most, and names that stand for numbers.
_PARTS: tuple[tuple[str, int, int, tuple[str, ...]], ...] = (
    ("minute", 0, 59, ()),
    ("hour", 0, 23, ()),
    ("day", 1, 31, ()),
    ("month", 1, 12, _MONTHS),
    ("weekday", 0, 7, _DAYS),
)
#: The 29th of February may be that far away, over the end of a century.
_FARTHEST = 8 * 366
#: Minutes between two times at least. A session costs something, and takes its time.
_LEAST = 5


class _Fields(NamedTuple):
    minutes: tuple[int, ...]
    hours: tuple[int, ...]
    days: frozenset[int]
    months: frozenset[int]
    #: Sunday is 0.
    weekdays: frozenset[int]
    #: Both are given, and then one of them is enough, as with every cron.
    is_either: bool

    def has(self, day: dt.date) -> bool:
        if day.month not in self.months:
            return False
        by_date, by_week = day.day in self.days, day.isoweekday() % 7 in self.weekdays
        return by_date or by_week if self.is_either else by_date and by_week

    def on(self, day: dt.date, zone: dt.tzinfo) -> Iterator[dt.datetime]:
        """The moments of a day, in no order that holds when the clocks are changed."""
        if not self.has(day):
            return
        every_hour = len(self.hours) == 24
        for hour in self.hours:
            for minute in self.minutes:
                shown = dt.datetime.combine(day, dt.time(hour, minute), zone)
                yield shown.astimezone(dt.UTC)
                if every_hour:
                    # The same moment, other than where the clock shows this twice.
                    again = shown.replace(fold=1)
                    if again.utcoffset() < shown.utcoffset():  # type: ignore[operator]
                        yield again.astimezone(dt.UTC)


class When(Record):
    #: `failure`: whenever a run on the default branch or a deployment of the project fails.
    kind: Literal["hourly", "daily", "weekdays", "weekly", "cron", "failure"]
    hour: Annotated[int, Field(ge=0, le=23)] = 9
    minute: Annotated[int, Field(ge=0, le=59)] = 0
    #: For once a week: Monday is 1 and Sunday 7.
    day: Annotated[int, Field(ge=1, le=7)] = 1
    #: Five parts, for who wants to write them.
    cron: Annotated[str, StringConstraints(max_length=100, strip_whitespace=True)] = ""
    #: For failures: how many of them are handled in a day at most.
    most: Annotated[int, Field(ge=1, le=20)] = 3

    @model_validator(mode="after")
    def _ever_comes(self) -> When:
        if self.kind == "failure":
            return self
        fields = self._fields
        gaps = [b - a for a, b in zip(fields.minutes, fields.minutes[1:], strict=False)]
        if any((hour + 1) % 24 in fields.hours for hour in fields.hours):
            gaps.append(60 - fields.minutes[-1] + fields.minutes[0])
        if min(gaps, default=_LEAST) < _LEAST:
            raise ValueError(f"at most every {_LEAST} minutes")
        # A leap year has all days that there are.
        year = (dt.date(2028, 1, 1) + dt.timedelta(days=each) for each in range(366))
        if not any(map(fields.has, year)) and fields.weekdays == frozenset(range(7)):
            raise ValueError("there is no such day")
        return self

    @cached_property
    def _fields(self) -> _Fields:
        if self.kind == "cron":
            return _read(self.cron)
        weekdays = {"weekdays": range(1, 6), "weekly": (self.day % 7,)}.get(self.kind, range(7))
        return _Fields(
            (self.minute,),
            tuple(range(24)) if self.kind == "hourly" else (self.hour,),
            frozenset(range(1, 32)),
            frozenset(range(1, 13)),
            frozenset(weekdays),
            is_either=False,
        )

    def after(self, moment: dt.datetime, zone: dt.tzinfo) -> dt.datetime | None:
        """The first time after a moment."""
        if self.kind == "failure":
            return None
        # What the clocks left out the day before may come only now.
        first = moment.astimezone(zone).date() - dt.timedelta(days=1)
        for each in range(_FARTHEST + 2):
            found = self._fields.on(first + dt.timedelta(days=each), zone)
            if due := min((at for at in found if at > moment), default=None):
                return due
        return None

    def latest(self, since: dt.datetime, until: dt.datetime, zone: dt.tzinfo) -> dt.datetime | None:
        """The last time after one moment and not after another."""
        if self.kind == "failure":
            return None
        last, first = (at.astimezone(zone).date() for at in (until, since))
        for each in range((last - first).days + 2):
            found = self._fields.on(last - dt.timedelta(days=each), zone)
            if due := max((at for at in found if since < at <= until), default=None):
                return due
        return None


def _read(cron: str) -> _Fields:
    parts = cron.lower().split()
    if len(parts) != len(_PARTS):
        raise ValueError("a cron expression has five parts")
    minutes, hours, days, months, weekdays = (
        _values(part, *about) for part, about in zip(parts, _PARTS, strict=True)
    )
    return _Fields(
        tuple(sorted(minutes)),
        tuple(sorted(hours)),
        days,
        months,
        frozenset(each % 7 for each in weekdays),
        is_either=not parts[2].startswith("*") and not parts[4].startswith("*"),
    )


def _values(
    part: str, called: str, least: int, most: int, names: tuple[str, ...]
) -> frozenset[int]:
    """`*`, `5`, `1-5`, `*/15`, `8-18/2`, `mon`, and several of them with a comma between."""

    def number(text: str) -> int:
        value = (
            least + names.index(text) if text in names else int(text) if text.isdecimal() else -1
        )
        if not least <= value <= most:
            raise ValueError(f"the {called} cannot be {text[:20]}")
        return value

    found: set[int] = set()
    for each in part.split(","):
        told = re.fullmatch(r"(\*|\w+)(?:-(\w+))?(?:/(\d{1,2}))?", each, re.ASCII)
        if not told or (told[1] == "*" and told[2]) or told[3] in ("0", "00"):
            raise ValueError(f"the {called} cannot be {each[:20]}")
        begin = least if told[1] == "*" else number(told[1])
        is_open = told[1] == "*" or (told[3] and not told[2])
        end = most if is_open else number(told[2]) if told[2] else begin
        if end < begin:
            raise ValueError(f"the {called} cannot be {each[:20]}")
        found |= set(range(begin, end + 1, int(told[3] or 1)))
    return frozenset(found)


def here() -> ZoneInfo:
    """The time zone of this machine, which may have moved since."""
    named = os.environ.get("TZ", "").removeprefix(":")
    place = Path("/etc/localtime").resolve().as_posix()
    for name in (named, place.partition("zoneinfo/")[2]):
        try:
            if name:
                return ZoneInfo(name)
        except KeyError, ValueError, OSError:
            continue
    return ZoneInfo("UTC")
