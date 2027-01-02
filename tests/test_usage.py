"""Tokens are counted from files as the programs write them."""

import datetime as dt
import json
import os
import sqlite3
import sys
import time
from pathlib import Path

import pytest

from touchstone import usage as usage_module
from touchstone.prices import Tokens
from touchstone.usage import Usage

NOW = dt.datetime.now(dt.UTC)
SECRET = "what was said"


def claude(id_, out, *, model="claude-opus-5-6", cwd="/gone/shop", at=NOW, **more):
    message = {
        "id": id_,
        "model": model,
        "content": [{"type": "text", "text": SECRET}],
        "usage": {
            "input_tokens": 1,
            "cache_read_input_tokens": 10,
            "cache_creation_input_tokens": 100,
            "cache_creation": {"ephemeral_1h_input_tokens": 60},
            "output_tokens": out,
        },
    }
    told = {"type": "assistant", "timestamp": at.isoformat(), "cwd": cwd, "effort": "medium"}
    return json.dumps(told | {"message": message} | more) + "\n"


def context(model, effort="high"):
    given = {"model": model, "effort": effort, "cwd": "/gone/pai"}
    told = {"type": "turn_context", "timestamp": NOW.isoformat(), "payload": given}
    return json.dumps(told) + "\n"


def count(total, out=5):
    used = {"input_tokens": 100, "cached_input_tokens": 80, "output_tokens": out}
    info = {"total_token_usage": {"total_tokens": total}, "last_token_usage": used}
    given = {"type": "token_count", "info": info}
    return json.dumps({"type": "event_msg", "timestamp": NOW.isoformat(), "payload": given}) + "\n"


@pytest.fixture
def home(tmp_path):
    (tmp_path / "claude" / "projects" / "a" / "s" / "subagents").mkdir(parents=True)
    (tmp_path / "codex" / "sessions" / "2027").mkdir(parents=True)
    (tmp_path / "codex" / "archived_sessions").mkdir()
    return tmp_path


@pytest.fixture
def usage(home):
    return Usage(home / "usage.sqlite", (home / "claude",), home / "codex")


def test_a_message_counts_once_with_what_its_last_line_says(home, usage):
    place = home / "claude" / "projects" / "a"
    (place / "one.jsonl").write_text(claude("m1", 3) + claude("m1", 7) + claude("m2", 1))
    (place / "fork.jsonl").write_text(claude("m1", 7, cwd="/gone/other"))
    (place / "s" / "subagents" / "x.jsonl").write_text(claude("m3", 2, isSidechain=True))
    assert usage.refresh()
    told = usage.told(7)
    assert sum(row["messages"] for row in told["rows"]) == 3
    assert sum(row["out"] for row in told["rows"]) == 10
    assert sum(row["written"] for row in told["rows"]) == 300
    dollars = 3 * (1 * 4 + 10 * 0.2 + 40 * 5 + 60 * 8) + 10 * 20
    assert sum(row["cost"] for row in told["rows"]) == pytest.approx(dollars / 1e6)
    assert told["efforts"] == [
        {"machine": "here", "provider": "claude", "model": "claude-opus-5-6", "effort": "medium"}
        | {"out": 10, "messages": 3}
    ]
    assert told["since"] == NOW.astimezone().date().isoformat() and not told["is_reading"]


def test_what_grows_is_read_on_and_a_half_line_waits(home, usage):
    path = home / "claude" / "projects" / "a" / "one.jsonl"
    whole = claude("m2", 4)
    path.write_text(claude("m1", 1) + whole[:50])
    usage.refresh()
    assert [row["out"] for row in usage.told(1)["rows"]] == [1]
    with path.open("a") as handle:
        handle.write(whole[50:])
    usage.refresh()
    assert [row["out"] for row in usage.told(1)["rows"]] == [5]
    # A shorter file is another one under the same name.
    path.write_text(claude("m9", 2))
    usage.refresh()
    assert [row["out"] for row in usage.told(1)["rows"]] == [7]


def test_codex_tokens_belong_to_the_model_of_their_turn(home, usage):
    path = home / "codex" / "sessions" / "2027" / "r.jsonl"
    path.write_text(context("gpt-6-sol") + count(105) + count(105))
    usage.refresh()
    with path.open("a") as handle:
        handle.write(count(210) + context("gpt-9-new", "low") + count(315))
    usage.refresh()
    # Moved to the archive it is the same session.
    path.rename(home / "codex" / "archived_sessions" / "r.jsonl")
    usage.refresh()
    known, new = sorted(usage.told(1)["rows"], key=lambda row: row["model"])
    assert (known["messages"], known["fresh"], known["cached"]) == (2, 40, 160)
    assert known["cost"] == pytest.approx((40 * 2 + 160 * 0.2 + 10 * 10) / 1e6)
    assert (new["model"], new["messages"], new["cost"]) == ("gpt-9-new", 1, None)
    assert known["project"] == "pai"


def test_what_is_odd_old_or_made_up_is_left_out(home, usage):
    place = home / "claude" / "projects" / "a"
    (place / "one.jsonl").write_text(
        '{"usage" "assistant"\n'
        + '{"type":"assistant","message":{"usage":{}}}\n'
        + claude("m1", 1, model="<synthetic>")
        + claude("m2", 2)
        + claude("m3", 3, at=NOW - dt.timedelta(days=3))
    )
    old = place / "old.jsonl"
    old.write_text(claude("m4", 4))
    os.utime(old, (time.time() - 40 * 86400,) * 2)
    usage.refresh()
    assert [row["out"] for row in usage.told(1)["rows"]] == [2]
    assert [row["out"] for row in usage.told(7)["rows"]] == [3, 2]


def test_a_project_is_the_repository_it_ran_in(home, usage):
    shop = home / "shop"
    (shop / ".git").mkdir(parents=True)
    (shop / "apps" / "ios").mkdir(parents=True)
    (home / "shop-two").mkdir()
    (home / "shop-two" / ".git").write_text(f"gitdir: {shop}/.git/worktrees/shop-two\n")
    folders = (shop / "apps" / "ios", shop / ".claude/worktrees/x/apps", home / "shop-two")
    lines = [claude(f"m{at}", 1, cwd=str(each)) for at, each in enumerate(folders)]
    (home / "claude" / "projects" / "a" / "one.jsonl").write_text("".join(lines))
    usage.refresh()
    assert [(row["project"], row["messages"]) for row in usage.told(1)["rows"]] == [("shop", 3)]


def test_others_are_added_once_and_nothing_said_is_kept(home, usage):
    (home / "claude" / "projects" / "a" / "one.jsonl").write_text(claude("m1", 1))
    usage.refresh()
    for _ in range(2):
        usage.add("gemini", "gemini-4", "shop", Tokens(fresh=5, out=6), NOW, "run-1")
    found = {row["provider"]: row["out"] for row in usage.told(1)["rows"]}
    assert found == {"claude": 1, "gemini": 6}
    assert SECRET.encode() not in b"".join(each.read_bytes() for each in home.glob("usage.sqlite*"))


def test_a_pass_that_runs_out_of_time_goes_on_later(home, usage):
    for name in "abc":
        (home / "claude" / "projects" / "a" / f"{name}.jsonl").write_text(claude(name, 1))
    assert not usage.refresh(patience=-1)
    assert sum(row["messages"] for row in usage.told(1)["rows"]) < 3
    assert usage.refresh()
    assert sum(row["messages"] for row in usage.told(1)["rows"]) == 3


#: The oldest Python a machine may have, where this one has it.
OLD = Path("/usr/bin/python3")


@pytest.fixture
def away(home):
    """Another machine: its own home, its own Python, and a shell that reaches it."""
    there = home / "there"
    (there / ".claude" / "projects" / "a").mkdir(parents=True)
    python = OLD if OLD.exists() else Path(sys.executable)

    def shell(command):
        asked = command.replace("exec python3", f"exec {python}")
        return ["/usr/bin/env", f"HOME={there}", "/bin/sh", "-c", asked]

    made = Usage(
        home / "usage.sqlite", (home / "claude",), home / "codex", here="mac", others={"box": shell}
    )
    made.records = there / ".claude" / "projects" / "a"
    return made


def test_another_machine_tells_its_own_use_and_only_what_is_new(home, away):
    (home / "claude" / "projects" / "a" / "one.jsonl").write_text(claude("m1", 1))
    path = away.records / "two.jsonl"
    stamp = NOW.strftime("%Y-%m-%dT%H:%M:%S.123Z")
    path.write_text(
        claude("m1", 1) + claude("m2", 4).replace(NOW.isoformat(), stamp) + claude("m3", 2)[:40]
    )
    away.refresh()
    assert away.ask("box")
    rows = {row["machine"]: row for row in away.told(2)["rows"]}
    assert rows["mac"]["out"] == 1 and rows["box"]["out"] == 4, "a copied message counts once"
    assert {each["machine"] for each in away.told(2)["efforts"]} == {"mac", "box"}
    # What was read is not asked for again, so a changed line of it is not seen.
    text = path.read_text().replace('"m2"', '"m8"')
    path.write_text(text + claude("m3", 2)[40:])
    assert away.ask("box")
    found = [row for row in away.told(2)["rows"] if row["machine"] == "box"]
    assert (sum(row["messages"] for row in found), sum(row["out"] for row in found)) == (2, 6)
    states = {each["machine"]: each for each in away.told(2)["machines"]}
    assert states["box"]["read"] and not states["box"]["problem"]
    kept = b"".join(each.read_bytes() for each in home.glob("usage.sqlite*"))
    assert SECRET.encode() not in kept


def test_what_another_machine_sends_says_nothing_that_was_said(away, monkeypatch):
    sent = []
    follow = usage_module.follow

    def spied(argv, line, **more):
        return follow(argv, lambda text: sent.append(text) or line(text), **more)

    monkeypatch.setattr(usage_module, "follow", spied)
    (away.records / "two.jsonl").write_text(claude("m2", 4))
    assert away.ask("box")
    assert "m2" in sent[0] and SECRET not in "".join(sent)


@pytest.mark.parametrize(
    ("ends", "problem"),
    [("exit 255", "it does not answer"), ("PATH=/nowhere; {}", "it has no Python")],
)
def test_a_machine_that_is_away_keeps_what_it_told(home, ends, problem):
    def shell(command):
        return ["/bin/sh", "-c", ends.format(command.partition("; ")[2])]

    usage = Usage(home / "u.sqlite", (home / "claude",), home / "codex", others={"box": shell})
    assert not usage.ask("box")
    [_, box] = usage.told(1)["machines"]
    assert box["problem"].startswith(problem) and box["read"] is None


def test_an_earlier_ledger_is_about_this_machine(home):
    path = home / "old.sqlite"
    with sqlite3.connect(path) as connection:
        connection.execute(
            "CREATE TABLE used (id TEXT PRIMARY KEY, at REAL NOT NULL, provider TEXT NOT NULL,"
            " model TEXT NOT NULL, effort TEXT NOT NULL, project TEXT NOT NULL,"
            " fresh INTEGER NOT NULL, cached INTEGER NOT NULL, written INTEGER NOT NULL,"
            " kept INTEGER NOT NULL, out INTEGER NOT NULL) WITHOUT ROWID"
        )
        row = ("m1", NOW.timestamp(), "claude", "claude-opus-5-6", "", "shop", 1, 0, 0, 0, 2)
        connection.execute(f"INSERT INTO used VALUES ({', '.join('?' * 11)})", row)
    usage = Usage(path, (home / "claude",), home / "codex", here="mac")
    usage.add("gemini", "gemini-4", "shop", Tokens(out=6), NOW, "run-1")
    found = {row["provider"]: row["machine"] for row in usage.told(1)["rows"]}
    assert found == {"claude": "mac", "gemini": "mac"}
