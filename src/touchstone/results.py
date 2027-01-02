"""What the work of each loop came to: what people took, what they declined, what it used."""

import datetime as dt
from collections import Counter
from typing import Any

from touchstone.journal import OPEN, Journal, Known


def measure(journal: Journal, days: int) -> list[dict[str, Any]]:
    """One entry for each loop that did something in the last `days`.

    Runs count by when they started, findings by when they were first raised.
    """
    since = (dt.datetime.now(dt.UTC) - dt.timedelta(days=days)).isoformat(timespec="milliseconds")
    runs = journal.spending(since)
    findings = journal.known(since)
    loops = sorted({row["loop"] for row in runs} | {found.loop for found in findings})
    return [
        _of(
            loop,
            [row for row in runs if row["loop"] == loop],
            [found for found in findings if found.loop == loop and found.pull],
        )
        for loop in loops
    ]


def _of(loop: str, runs: list[Any], pulls: list[Known]) -> dict[str, Any]:
    merged = sum(pull.state == "merged" for pull in pulls)
    declined = [pull for pull in pulls if pull.state == "closed"]
    decided = merged + len(declined)
    tokens = sum(row["tokens"] or 0 for row in runs)
    # One session of unknown price makes the sum unknown, not smaller.
    known = all(row["unpriced"] == 0 for row in runs)
    cost = round(sum(row["cost"] or 0 for row in runs), 4) if known else None
    return {
        "loop": loop or "unknown",
        "runs": sum(row["follows"] is None for row in runs),
        "follow_ups": sum(row["follows"] is not None for row in runs),
        "outcomes": dict(Counter(row["outcome"] or "running" for row in runs).most_common()),
        "pulls": len(pulls),
        "merged": merged,
        "declined": len(declined),
        "open": sum(pull.state in OPEN for pull in pulls),
        # Open ones are left out: nobody has decided yet.
        "merge_rate": round(merged / decided, 3) if decided else None,
        "tokens": tokens,
        "cost": cost,
        # Everything the loop used, its fruitless runs too.
        "tokens_per_merge": round(tokens / merged) if merged else None,
        "cost_per_merge": round(cost / merged, 4) if merged and cost is not None else None,
        "reasons": [{"title": pull.title, "reason": pull.reason} for pull in declined],
    }


def describe(measured: list[dict[str, Any]], days: int) -> list[str]:
    lines = []
    for each in measured:
        outcomes = ", ".join(f"{count} {name}" for name, count in each["outcomes"].items())
        decided = each["merged"] + each["declined"]
        rate = f"{each['merge_rate']:.0%} of {decided} decided" if decided else "none decided yet"
        lines += [
            f"{each['loop']}, last {days} days",
            f"  runs           {each['runs']}, and {each['follow_ups']} follow-ups"
            + (f": {outcomes}" if outcomes else ""),
            f"  pull requests  {each['pulls']}: {each['merged']} merged,"
            f" {each['declined']} declined, {each['open']} open",
            f"  merge rate     {rate}",
            f"  used           {_used(each['tokens'], each['cost'])}",
        ]
        if each["merged"]:
            per = _used(each["tokens_per_merge"], each["cost_per_merge"])
            lines.append(f"  per merge      {per}")
        lines += [f"  declined       {item['title']}: {item['reason']}" for item in each["reasons"]]
    return lines or [f"nothing ran in the last {days} days"]


def _used(tokens: int, cost: float | None) -> str:
    price = "an unknown price" if cost is None else f"an estimated ${cost:.2f}"
    return f"{tokens:,} tokens, {price}"
