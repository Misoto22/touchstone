"""Sessions of other programs: their records, real processes, and a stand-in for `claude`."""

import base64
import contextlib
import json
import os
import shutil
import signal
import sqlite3
import struct
import sys
import threading
import time
import zlib
from functools import partial
from pathlib import Path
from types import SimpleNamespace

import pytest
from conftest import git
from starlette.testclient import TestClient
from test_control import settle

from touchstone import conventions, serving
from touchstone.control import there
from touchstone.control.naming import Names
from touchstone.control.outbox import Outbox
from touchstone.control.routes import Control, routes
from touchstone.control.sessions import Begin, Silent
from touchstone.control.settings import Machine, Settings, Steward
from touchstone.conventions import Rules
from touchstone.gate import Gate
from touchstone.stewards import Said, Stewards

OLD = "11111111-1111-4111-8111-111111111111"
BOT = "22222222-2222-4222-8222-222222222222"
CODEX = "33333333-3333-4333-8333-333333333333"
CLAUDE = """
import json, os, sys, time
from pathlib import Path
here = Path(__file__).parent
if sys.argv[1] in ("auth", "mcp"):
    sys.exit(0)
if any("disableAllHooks" in each for each in sys.argv):
    # Asked only which servers it has.
    for line in sys.stdin:
        asked = json.loads(line)["request_id"]
        mail = {"name": "claude.ai Mail", "status": "connected", "tools": [{}, {}],
            "config": {"url": "https://mail.example/mcp?k=hidden"},
            "serverInfo": {"title": "Mail", "icons": [
                {"src": "https://mail.example/i.svg"}, {"src": "data:image/png;base64,aWNvbg=="}]}}
        print(json.dumps({"type": "control_response", "response": {"request_id": asked,
            "response": {"mcpServers": [mail]}}}), flush=True)
option = {a: b for a, b in zip(sys.argv, sys.argv[1:] + [""])}
def note(text):
    with (here / "seen.jsonl").open("a") as handle:
        handle.write(json.dumps({"argv": sys.argv[1:], "stdin": text, "cwd": os.getcwd()}) + "\\n")
def put(**told):
    print(json.dumps(told), flush=True)
if "--json-schema" in option:
    note(sys.stdin.read())
    told = json.loads((here / "report.json").read_text())
    put(is_error=False, structured_output=told, usage={"output_tokens": 7})
    sys.exit()
id_ = option.get("--session-id") or option.get("--resume")
home = Path(os.environ["HOME"]) / ".claude" / "projects" / "a"
home.mkdir(parents=True, exist_ok=True)
at = "2027-01-01T00:00:00Z"
def write(kind, said):
    with (home / f"{id_}.jsonl").open("a") as handle:
        handle.write(json.dumps({"type": kind, "cwd": os.getcwd(), "timestamp": at,
            "entrypoint": "sdk-cli", "message": {"content": said, "model": "fake-1"}}) + "\\n")
def hear():
    while True:
        line = sys.stdin.readline()
        if not line:
            sys.exit()
        told = json.loads(line)
        if told.get("request", {}).get("subtype") != "initialize":
            return told
        about = [{"name": "compact", "description": "Sum up", "argumentHint": "<how>"},
            {"name": "mend", "description": "Mend it (project)", "source": "project",
             "descriptionEnding": " (project)"}]
        put(type="control_response", response={"subtype": "success",
            "request_id": told["request_id"], "response": {"commands": about}})
while True:
    told = hear()
    if told["type"] != "user":
        note(json.dumps(told))
        continue
    text = told["message"]["content"]
    note(text)
    put(type="system", subtype="init", mcp_servers=[{"name": "notes", "status": "needs-auth"},
        {"name": "claude.ai Mail", "status": "connected"}])
    write("user", text)
    if text.startswith("ask "):
        tool, given = json.loads(text[4:])
        rule = {"type": "addRules", "behavior": "allow", "rules": []}
        put(type="control_request", request_id="r1", request={"subtype": "can_use_tool",
            "tool_name": tool, "input": given, "permission_suggestions": [rule]})
        text = json.dumps(hear()["response"]["response"])
    if text == "slowly":
        def event(kind, **more):
            put(type="stream_event", event={"type": "content_block_" + kind} | more)
        event("start", content_block={"type": "text", "text": ""})
        for each in ("done: ", "slow", "ly"):
            event("delta", delta={"type": "text_delta", "text": each})
            time.sleep(0.4)
        event("stop")
    write("assistant", [{"type": "text", "text": "done: " + text}])
    if text == "fail":
        put(type="result", is_error=True, result="no allowance left")
        sys.exit(1)
    if text == "take long":
        note(json.dumps(hear()))
    put(type="result", is_error=False)
"""


def lines(path, *told):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text("".join(json.dumps(each) + "\n" for each in told))


@pytest.fixture
def home(tmp_path, monkeypatch):
    place = tmp_path / "home"
    folder = place / "code" / "project"
    folder.mkdir(parents=True)
    git(folder, "init", "--quiet", "--initial-branch", "main")
    git(folder, "commit", "-qm", "x", "--allow-empty")
    tool = {"type": "tool_use", "id": "t1", "name": "Bash", "input": {"command": "ls\nmore"}}
    lines(
        place / ".claude" / "projects" / "a" / f"{OLD}.jsonl",
        {"type": "user", "cwd": str(folder), "entrypoint": "cli", "permissionMode": "auto"}
        | {"message": {"content": "<system-reminder>noise</system-reminder>Mend the door"}},
        {"type": "assistant", "effort": "high"}
        | {"message": {"model": "m-1", "content": [{"type": "text", "text": "I look."}, tool]}},
        {"type": "user"}
        | {"message": {"content": [{"type": "tool_result", "tool_use_id": "t1", "content": "x"}]}},
        {"type": "assistant", "isSidechain": True, "message": {"content": []}},
        {"type": "custom-title", "customTitle": "The door"},
    )
    lines(
        place / ".claude" / "projects" / "a" / f"{BOT}.jsonl",
        {"type": "user", "cwd": str(folder), "entrypoint": "sdk-py", "message": {"content": "x"}},
    )
    said = {"type": "UserMessage", "content": [{"type": "text", "text": "Paint the wall"}]}
    lines(
        place / ".codex" / "sessions" / "2027" / "01" / "01" / f"rollout-x-{CODEX}.jsonl",
        {"type": "session_meta", "payload": {"cwd": str(folder), "originator": "cli"}},
        {"type": "turn_context", "payload": {"model": "gpt", "effort": "low"}},
        {"type": "event_msg", "payload": {"type": "item_completed", "item": said}},
    )
    quiet = time.time() - 3600
    for path in place.rglob("*.jsonl"):
        os.utime(path, (quiet, quiet))
    bin_ = place / ".local" / "bin"
    bin_.mkdir(parents=True)
    (bin_ / "claude").write_text(f"#!{sys.executable}\n{CLAUDE}")
    (bin_ / "claude").chmod(0o755)
    monkeypatch.setenv("HOME", str(place))
    monkeypatch.setenv("PATH", f"{bin_}:/usr/bin:/bin")

    def seen():
        kept = bin_ / "seen.jsonl"
        return [json.loads(each) for each in kept.read_text().splitlines()] if kept.exists() else []

    yield SimpleNamespace(at=place, seen=seen, folder=str(folder), bin=bin_)
    # Nothing that a test began stays open after it.
    for path in (place / ".local" / "state" / "touchstone" / "sessions").glob("*.json"):
        with contextlib.suppress(OSError, ValueError, KeyError):
            os.killpg(json.loads(path.read_text())["pid"], signal.SIGKILL)


@pytest.fixture
def control(home, tmp_path, monkeypatch):
    # Only who asks for names gets any, so what a test sees was begun by it.
    conventions.change(conventions.Changed(rules=Rules(named=False)))
    settings = Settings(sessions=True, machines={"here": Machine(name="Here")})
    made = Control(settings, tmp_path / "control.sqlite")
    # Homebrew's own programs must not take the place of the stand-in.
    script = made.sessions._script.replace('"/opt/homebrew/bin", "/usr/local/bin", ', "")
    monkeypatch.setattr(made.sessions, "_script", script)
    monkeypatch.setattr(made.sessions, "_shells", {"here": lambda _: [sys.executable, "-"]})
    return made


@pytest.fixture
def client(control):
    gate = Gate((), local=True)
    app = serving.build(serving.Desk(()), gate, routes(control, gate))
    return TestClient(app, base_url="http://localhost")


def listed(client):
    found = {}

    def ask():
        found.update(client.get("/v1/sessions").json())
        return found["sessions"] and found["environments"][0]["is_known"]

    settle(ask)
    return found


def test_sessions_of_people_are_listed_with_where_they_are(client, home):
    told = listed(client)
    door, wall = sorted(told["sessions"], key=lambda each: each["provider"])
    assert (door["title"], door["project"], door["machine"]) == ("The door", "project", "here")
    assert (door["model"], door["effort"], door["mode"]) == ("m-1", "high", "auto")
    assert (wall["title"], wall["model"]) == ("Paint the wall", "gpt")
    assert "home" not in door, "where an account lives is nobody's business"
    [there] = told["environments"]
    assert [each["folder"] for each in there["folders"]] == [home.folder]
    assert there["programs"][0] == {"id": "claude", "is_installed": True, "is_signed_in": True}


def test_what_was_said_is_read_piece_by_piece(client):
    at = f"/v1/sessions/here/claude/{OLD}"
    told = client.get(at).json()
    assert [each["kind"] for each in told["items"]] == ["user", "text", "tool", "ended"]
    assert told["items"][0]["text"] == "Mend the door"
    assert (told["items"][2]["tool"], told["items"][2]["text"]) == ("Bash", "ls")
    assert client.get(f"{at}?after={told['next']}").json()["items"] == []
    assert client.get(f"/v1/sessions/here/claude/{BOT[:-1]}9").status_code == 422
    assert client.get(f"/v1/sessions/nowhere/claude/{OLD}").status_code == 422


def png(width, height):
    """A grey picture, without anything that could draw one."""

    def piece(kind, data):
        return (
            struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
        )

    rows = zlib.compress((b"\0" + b"\x80" * width) * height)
    head = struct.pack(">IIBBBBB", width, height, 8, 0, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + piece(b"IHDR", head) + piece(b"IDAT", rows) + piece(b"IEND", b"")


def block(data, kind="image/png"):
    source = {"type": "base64", "media_type": kind, "data": base64.b64encode(data).decode()}
    return {"type": "image", "source": source}


def record(home, *content):
    path = home.at / ".claude" / "projects" / "a" / f"{OLD}.jsonl"
    with path.open("a") as handle:
        for each in content:
            handle.write(json.dumps({"type": "user", "message": {"content": each}}) + "\n")
    return f"/v1/sessions/here/claude/{OLD}"


def test_pictures_are_told_by_name_and_given_one_by_one(client, home):
    drawn = png(640, 480)
    text = {"type": "text", "text": "[Image #1] Like this"}
    at = record(home, [block(drawn), text], [block(b"<svg/>", "image/svg+xml")])
    told = client.get(at)
    shown, hidden = told.json()["items"][-2:]
    assert base64.b64encode(drawn).decode() not in told.text
    assert shown["text"] == "[Image #1] Like this"
    [picture] = shown["pictures"]
    assert (picture["type"], picture["width"], picture["height"]) == ("image/png", 640, 480)
    assert (hidden["text"], hidden["pictures"]) == ("[image]", []), "it cannot be shown"

    found = client.get(f"{at}/pictures/{picture['id']}")
    assert (found.content, found.headers["content-type"]) == (drawn, "image/png")
    assert "immutable" in found.headers["cache-control"]
    small = client.get(f"{at}/pictures/{picture['id']}?width=320").content
    assert struct.unpack(">I", small[16:20])[0] == (320 if shutil.which("sips") else 640)
    for other in (picture["id"][:-1] + "x", picture["id"][:-16] + "0" * 16, "0-0-" + "0" * 16):
        assert client.get(f"{at}/pictures/{other}").status_code == 422


def test_pictures_are_for_those_who_may_read_the_session(control, home):
    at = record(home, [block(png(8, 8))])
    gate = Gate(("me@example.com",), local=False)
    app = serving.build(serving.Desk(()), gate, routes(control, gate))
    client = TestClient(app, base_url="http://localhost")
    me = {"tailscale-user-login": "me@example.com"}
    path = f"{at}/pictures/" + client.get(at, headers=me).json()["items"][-1]["pictures"][0]["id"]
    assert client.get(path, headers=me).status_code == 200
    assert client.get(path).status_code == 401
    other = {"tailscale-user-login": "you@example.com"}
    assert client.get(path, headers=other).status_code == 403


def test_a_line_longer_than_a_piece_is_read_both_ways(client, control, home, monkeypatch):
    script = control.sessions._script.replace("PIECE = 200_000, 1_500_000", "PIECE = 200_000, 900")
    monkeypatch.setattr(control.sessions, "_script", script)
    large = block(png(8, 8) + bytes(3000))
    at = record(home, "Before", [large], "After")
    told = client.get(at).json()
    texts = []
    while True:
        texts = [(e["text"], len(e.get("pictures", ()))) for e in told["items"]] + texts
        if not told["start"]:
            break
        told = client.get(f"{at}?before={told['start']}").json()
    assert texts[0][0] == "Mend the door"
    assert texts[-3:] == [("Before", 0), ("", 1), ("After", 0)]
    onward, place = [], 0
    while True:
        told = client.get(f"{at}?after={place}").json()
        if told["next"] == place:
            break
        place, onward = told["next"], onward + told["items"]
    assert [e["text"] for e in onward][-3:] == ["Before", "", "After"]


def test_pictures_of_codex_are_found_too(client, home):
    kept = home.at / "drawn.png"
    kept.write_bytes(png(30, 20))
    url = "data:image/png;base64," + base64.b64encode(png(10, 20)).decode()
    content = [
        {"type": "input_image", "image_url": url},
        {"type": "local_image", "path": str(kept)},
        {"type": "local_image", "path": str(home.at / "gone.png")},
    ]
    [path] = home.at.glob(".codex/sessions/*/*/*/*.jsonl")
    item = {"type": "UserMessage", "content": content}
    with path.open("a") as handle:
        told = {"type": "event_msg", "payload": {"type": "item_completed", "item": item}}
        handle.write(json.dumps(told) + "\n")
    at = f"/v1/sessions/here/codex/{CODEX}"
    last = client.get(at).json()["items"][-1]
    assert last["text"] == "[image]"
    assert [(e["width"], e["height"]) for e in last["pictures"]] == [(10, 20), (30, 20)]
    assert client.get(f"{at}/pictures/{last['pictures'][1]['id']}").content == kept.read_bytes()


JPEG = b"\xff\xd8\xff\xe0\0\x04ab\xff\xc2\0\x11\x08\0\x14\0\x1e" + bytes(12)


@pytest.mark.parametrize(
    ("head", "told"),
    [
        (JPEG, ("image/jpeg", 30, 20)),
        (b"GIF89a\x1e\0\x14\0", ("image/gif", 30, 20)),
        (b"RIFF0000WEBPVP8X" + bytes(8) + b"\x1d\0\0\x13\0\0", ("image/webp", 30, 20)),
        (
            b"RIFF0000WEBPVP8L" + bytes(4) + b"\x2f" + struct.pack("<I", 29 | 19 << 14),
            ("image/webp", 30, 20),
        ),
        (b"RIFF0000WEBPVP8 " + bytes(10) + b"\x1e\0\x14\0", ("image/webp", 30, 20)),
        (b"<svg", None),
        (b"\xff\xd8\xff", None),
    ],
)
def test_the_size_of_a_picture_is_in_how_it_begins(head, told):
    assert there.measured(head) == told


def test_a_session_goes_on_with_what_the_owner_says(client, home):
    at = f"/v1/sessions/here/claude/{OLD}"
    made = client.post(at, json={"text": "And the lock", "mode": "auto", "effort": "high"})
    assert (made.status_code, made.json()) == (201, {"id": OLD})
    settle(lambda: "done: And the lock" in client.get(at).text)
    [call] = home.seen()
    assert (call["stdin"], call["cwd"]) == ("And the lock", home.folder)
    assert "And the lock" not in call["argv"], "everybody can read a list of processes"
    assert call["argv"][call["argv"].index("--permission-mode") + 1] == "auto"


def test_a_new_session_begins_works_and_is_stopped(client, home):
    listed(client)
    wish = {"text": "take long", "folder": home.folder, "provider": "claude", "apart": True}
    made = client.post("/v1/sessions/here", json=wish)
    at = f"/v1/sessions/here/claude/{made.json()['id']}"
    settle(lambda: client.get(at).json()["is_running"] and home.seen())
    [call] = home.seen()
    assert "/code/.worktrees/project/session-" in call["cwd"]
    branch = git(call["cwd"], "branch", "--show-current")
    assert branch.startswith("feat/session-")
    told = call["argv"][call["argv"].index("--append-system-prompt") + 1]
    assert branch in told and "## Why" in told
    assert "--settings" in call["argv"]
    assert client.post(f"{at}/stop", json={}).status_code == 204
    settle(lambda: not client.get(at).json()["is_running"])


def test_another_provider_takes_a_session_over(client, home):
    listed(client)
    old = next(each for each in listed(client)["sessions"] if each["provider"] == "codex")
    wish = {"text": "Go on", "provider": "claude", "after": {"provider": "codex", "id": old["id"]}}
    made = client.post("/v1/sessions/here", json=wish)
    assert made.status_code == 201 and made.json()["id"] != old["id"]
    settle(home.seen)
    [call] = home.seen()
    assert call["cwd"] == old["folder"]
    assert "Owner: Paint the wall" in call["stdin"] and call["stdin"].endswith("Go on")
    wish["after"]["id"] = BOT[:-1] + "9"
    assert client.post("/v1/sessions/here", json=wish).status_code == 422


def test_why_a_turn_failed_is_told(client, home):
    listed(client)
    made = client.post("/v1/sessions/here", json={"text": "fail", "folder": home.folder}).json()
    at = f"/v1/sessions/here/claude/{made['id']}"
    settle(lambda: client.get(at).json()["problem"] == "no allowance left")


@pytest.mark.parametrize(
    "wish",
    [
        {"text": "x", "folder": "/etc"},
        {"text": "x", "folder": "~/nowhere"},
        {"text": "x", "folder": "~/code/project", "name": "a b"},
        {"text": "x", "folder": "~/code/project", "mode": "bypassPermissions"},
        {"text": ""},
    ],
)
def test_what_cannot_begin_is_refused(client, wish):
    listed(client)
    assert client.post("/v1/sessions/here", json=wish).status_code == 422


def test_a_machine_without_the_repository_gets_it_where_the_rules_say(client, control, home):
    listed(client)
    (home.bin / "gh").write_text('#!/bin/sh\ngit clone -q "$HOME/code/project" "$4"\n')
    (home.bin / "gh").chmod(0o755)
    control.sessions.project_of = lambda name: ("Two Things", False)
    wish = {"text": "x", "repository": "someone/other", "apart": True}
    work = {"type": "fix", "scope": "api", "topic": "door"}
    assert client.post("/v1/sessions/here", json=wish | {"work": work}).status_code == 201
    settle(home.seen)
    [call] = home.seen()
    assert call["cwd"].endswith("/code/.worktrees/other/door")
    assert git(call["cwd"], "branch", "--show-current") == "fix(api)/door"
    assert (home.at / "code" / "two-things" / "other" / ".git").is_dir()
    again = client.post("/v1/sessions/here", json=wish | {"work": work})
    assert "already" in again.json()["problem"]


def test_sessions_stay_closed_until_the_owner_opens_them(tmp_path):
    gate = Gate((), local=True)
    closed = Control(Settings(), tmp_path / "control.sqlite")
    client = TestClient(
        serving.build(serving.Desk(()), gate, routes(closed, gate)), base_url="http://localhost"
    )
    assert "switched off" in client.get("/v1/sessions").json()["problem"]


def steward(control, acts=False):
    notes, counted = [], []
    project = {"name": "Project", "repositories": [{"repository": "someone/project"}]}
    made = Stewards(
        Steward(acts=acts),
        control.sessions,
        control.outbox.put,
        lambda name: project if name == "Project" else None,
        lambda *note: notes.append(note),
        lambda *count: counted.append(count),
    )
    settle(lambda: len(made.told("Project")["sessions"]) == 2)
    made.notes, made.counted = notes, counted
    return made


def report(home, *orders):
    stream = {"title": "Door", "state": "waiting", "line": "It hangs.", "sessions": [OLD]}
    told = {"headline": "One door", "mood": "waiting", "streams": [stream], "answer": "Yes."}
    (home.bin / "report.json").write_text(json.dumps(told | {"orders": orders}))


SAY = {"kind": "say", "why": "it asked", "session": OLD, "text": "Go on"}


def settled(made):
    settle(lambda: not made.told("Project")["is_working"])
    return made.told("Project")


def test_a_steward_reads_the_sessions_and_reports(control, home):
    made = steward(control)
    report(home, SAY, SAY | {"session": BOT}, {"kind": "begin", "why": "", "folder": "/etc"})
    made.ask("Project", Said(language="zh-Hans"), "me")
    told = settled(made)
    assert (told["report"]["headline"], told["is_old"], told["problem"]) == ("One door", False, "")
    assert [each["session"] for each in told["report"]["orders"]] == [OLD], "only what it knows"
    [call] = home.seen()
    assert "Mend the door" in call["stdin"] and "zh-Hans" in call["stdin"]
    assert call["argv"][call["argv"].index("--tools") + 1] == ""
    assert made.counted[0][2].out == 7


def test_an_order_waits_for_a_tap_and_is_carried_out_once(control, home):
    made = steward(control)
    report(home, SAY)
    made.ask("Project", Said(text="Let it go on"), "me")
    told = settled(made)
    assert [each["who"] for each in told["said"]] == ["owner", "steward"]
    assert len(home.seen()) == 1
    assert made.carry_out("Project", 0, "me")["session"] == OLD
    settle(lambda: len(home.seen()) == 2)
    assert home.seen()[1]["stdin"] == "Go on"
    with pytest.raises(Exception, match="not open any more"):
        made.carry_out("Project", 0, "me")


@pytest.mark.parametrize(("words", "calls"), [("Let it go on", 2), ("", 1)])
def test_it_acts_by_itself_only_on_the_words_of_its_owner(control, home, words, calls):
    made = steward(control, acts=True)
    report(home, SAY)
    made.ask("Project", Said(text=words), "me")
    told = settled(made)
    assert told["report"]["orders"][0]["done"] is bool(words)
    settle(lambda: len(home.seen()) >= calls)
    assert len(home.seen()) == calls


def waiting(client):
    return client.get("/v1/sessions").json()["waiting"]


def test_what_a_busy_session_cannot_hear_waits_for_it_in_order(client, control, home):
    listed(client)
    wish = {"text": "take long", "folder": home.folder}
    id_ = client.post("/v1/sessions/here", json=wish).json()["id"]
    settle(home.seen)
    talk = f"/v1/sessions/here/claude/{id_}"
    for text in ("first", "second"):
        # It is open, but it does not think as hard as is asked for now.
        told = client.post(talk, json={"text": text, "effort": "max"})
        assert (told.status_code, list(told.json())) == (202, ["waiting"])
    control.outbox.work()
    assert [each["text"] for each in waiting(client)] == ["first", "second"]
    client.request("DELETE", f"/v1/sessions/waiting/{waiting(client)[1]['id']}", json={})
    client.post(f"{talk}/stop", json={})

    def over():
        control.outbox.work()
        return not waiting(client)

    settle(over)
    settle(lambda: home.seen()[-1]["stdin"] == "first")
    assert json.loads(home.seen()[1]["stdin"])["request"] == {"subtype": "interrupt"}


def test_what_is_for_later_waits_for_the_end_of_the_turn(client, control, home):
    listed(client)
    wish = {"text": "take long", "folder": home.folder}
    id_ = client.post("/v1/sessions/here", json=wish).json()["id"]
    talk = f"/v1/sessions/here/claude/{id_}"
    settle(lambda: client.get(talk).json()["items"])
    for text in ("first", "second", "third"):
        assert client.post(talk, json={"text": text, "later": True}).status_code == 202
    # So does a command, which the program does not take while it works, but no path.
    assert client.post(talk, json={"text": "/compact now"}).status_code == 202
    assert [(e["text"], e["later"], e["problem"]) for e in waiting(client)] == [
        (text, True, "") for text in ("first", "second", "third", "/compact now")
    ]
    first, second, third, last = (f"/v1/sessions/waiting/{e['id']}" for e in waiting(client))
    assert client.put(third, json={"place": 0}).status_code == 204
    assert client.put(first, json={"text": "first, but better"}).status_code == 204
    assert client.put(first, json={"text": ""}).status_code == 422
    client.request("DELETE", last, json={})
    told = [each["text"] for each in waiting(client)]
    assert told == ["third", "first, but better", "second"]
    # Into this turn, past all the others. That ends it here, and the others go one by one.
    assert client.put(second, json={"now": True}).status_code == 204
    settle(lambda: not waiting(client))
    said = lambda: [e["text"] for e in client.get(talk).json()["items"] if e["kind"] == "user"]  # noqa: E731
    settle(lambda: said()[-1] == "first, but better")
    assert said() == ["take long", "third", "first, but better"]
    assert any("second" in each["stdin"] for each in home.seen())
    assert client.put(second, json={"text": "x"}).status_code == 422
    # Where nothing goes on there is nothing to wait for.
    settle(lambda: not client.get(talk).json()["is_running"])
    assert client.post(talk, json={"text": "/tmp/x is full", "later": True}).status_code == 201


def test_the_order_of_what_waited_before_is_kept(tmp_path):
    path = tmp_path / "outbox.sqlite"
    with sqlite3.connect(path) as db:
        db.execute(
            "CREATE TABLE outbox (id INTEGER PRIMARY KEY, at TEXT NOT NULL, machine TEXT NOT NULL,"
            " provider TEXT NOT NULL, session TEXT NOT NULL, wish TEXT NOT NULL,"
            " state TEXT NOT NULL, problem TEXT NOT NULL)"
        )
        for text in ("one", "two"):
            row = ("2027-01-01T00:00:00+00:00", "here", "claude", "s", Begin(text=text))
            db.execute(
                "INSERT INTO outbox (at, machine, provider, session, wish, state, problem)"
                " VALUES (?, ?, ?, ?, ?, 'waiting', '')",
                (*row[:4], row[4].model_dump_json(by_alias=True)),
            )
    for _ in range(2):
        outbox = Outbox(path, lambda *_: "", lambda *_: "away")
        assert [each.text for each in outbox.told()] == ["one", "two"]


def test_commands_are_known_when_nothing_is_open_any_more(client, control, home):
    listed(client)

    def known(folder):
        told = client.get("/v1/sessions/here/commands", params={"folder": folder}).json()
        return [(each["name"], each["about"], each["hint"]) for each in told["commands"]]

    assert known(home.folder) == []
    wish = {"text": "hello", "folder": home.folder}
    client.post("/v1/sessions/here", json=wish)
    settle(lambda: known(home.folder))
    both = [("compact", "Sum up", "<how>"), ("mend", "Mend it", "")]
    assert known(home.folder) == both
    began = len(home.seen())
    # Elsewhere only what is not of that project, and nothing is started to find out.
    assert known(str(home.at / "code" / "other")) == both[:1]
    assert len(home.seen()) == began
    # With another account nothing is known.
    assert control.sessions.completing.commands("here", home.folder, "~/.other")["commands"] == []


def test_files_are_found_by_their_letters(client, control, home, monkeypatch):
    listed(client)
    folder = Path(home.folder)
    for name in ("src/cart/store.ts", "src/cart/store.test.ts", "docs/my store.md", "gone.txt"):
        (folder / name).parent.mkdir(parents=True, exist_ok=True)
        (folder / name).write_text("x")
    (folder / ".gitignore").write_text("*.log\n")
    git(folder, "add", ".")
    git(folder, "commit", "-qm", "files")
    (folder / "gone.txt").unlink()
    (folder / "noise.log").write_text("x")
    (folder / ".env").write_text("KEY=hidden")

    def found(words, place=home.folder):
        asked = {"folder": place, "words": words}
        return client.get("/v1/sessions/here/files", params=asked)

    asked = []
    ask = control.sessions.completing._ask
    monkeypatch.setattr(
        control.sessions.completing, "_ask", lambda *a, **b: asked.append(a) or ask(*a, **b)
    )
    told = found("").json()["files"]
    # What is new comes first, and of a secret there is only the name.
    assert told[0] == ".env" and "hidden" not in found("").text
    assert {"src/", "src/cart/", "docs/my store.md"} <= set(told)
    assert not {"gone.txt", "noise.log"} & set(told)
    both = ["src/cart/store.ts", "src/cart/store.test.ts"]
    assert found("store").json()["files"][:2] == both
    assert found("CART/st").json()["files"][0] == "src/cart/store.ts"
    assert found("scst").json()["files"][0] == "src/cart/store.ts"
    assert found("[x").json()["files"] == []
    # No letter starts anything there.
    assert len(asked) == 1
    assert found("", "/etc").status_code == 422
    (home.at / "plain").mkdir()
    assert found("", str(home.at / "plain")).json()["files"] == []


def test_nothing_is_begun_while_enough_work_or_the_machine_is_away(client, control, home):
    listed(client)
    control.outbox._holds = lambda *_: "this machine does not answer"
    wish = {"text": "hello", "folder": home.folder}
    assert client.post("/v1/sessions/here", json=wish).status_code == 202
    assert waiting(client)[0]["problem"] == "this machine does not answer"
    assert not home.seen()
    control.outbox._holds = control.sessions.holds
    control.outbox.work()
    assert not waiting(client)


def test_what_may_have_arrived_is_not_sent_again(tmp_path):
    sent = []

    def send(machine, wish, provider, session):
        sent.append(wish.text)
        raise Silent("this machine does not answer")

    held = ["it is away"]
    outbox = Outbox(tmp_path / "outbox.sqlite", send, lambda *_: held[0])
    outbox.put("here", Begin(text="x"), "claude", "one")
    held[0] = ""
    outbox.work()
    outbox.work()
    assert sent == ["x"] and [each.state for each in outbox.told()] == ["unsure"]
    # The service ended in the middle of it.
    outbox._mark(1, "going")
    again = Outbox(tmp_path / "outbox.sqlite", send, lambda *_: "")
    again.work()
    assert sent == ["x"] and [each.state for each in again.told()] == ["unsure"]
    again.take_back(1)
    assert not again.told()


def test_an_archived_session_is_away_until_somebody_goes_on_with_it(client, home):
    def away():
        return [
            each["id"]
            for each in client.get("/v1/sessions").json()["sessions"]
            if each["is_archived"]
        ]

    listed(client)
    at = f"/v1/sessions/here/claude/{OLD}"
    assert away() == []
    assert client.request("PUT", f"{at}/archive", json={}).status_code == 204
    assert away() == [OLD] and client.get(at).json()["session"]["is_archived"]
    assert client.request("DELETE", f"{at}/archive", json={}).status_code == 204
    assert away() == []
    client.request("PUT", f"{at}/archive", json={})
    [record] = home.at.rglob(f"{OLD}.jsonl")
    later = time.time() + 60
    os.utime(record, (later, later))
    assert not client.get(at).json()["session"]["is_archived"]


def test_a_session_has_the_name_and_the_place_its_owner_gives_it(client, home):
    def label():
        [one] = [e for e in client.get("/v1/sessions").json()["sessions"] if e["id"] == OLD]
        return one["label"], one["is_pinned"], one["title"]

    listed(client)
    at = f"/v1/sessions/here/claude/{OLD}"
    [record] = home.at.rglob(f"{OLD}.jsonl")
    before = record.read_bytes()
    wish = {"label": " My door ", "is_pinned": True}
    assert client.put(f"{at}/label", json=wish).status_code == 204
    assert label() == ("My door", True, "The door")
    assert client.get(at).json()["session"]["label"] == "My door"
    assert client.put(f"{at}/label", json={}).status_code == 204
    assert label() == ("", False, "The door") and record.read_bytes() == before
    assert client.put(f"/v1/sessions/nowhere/claude/{OLD}/label", json={}).status_code == 422


def test_what_is_new_is_answered_as_soon_as_it_is_there(client, home):
    at, now = f"/v1/sessions/here/claude/{OLD}", {"Prefer": "wait=20"}
    [record] = home.at.rglob(f"{OLD}.jsonl")
    place = client.get(at).json()["next"]
    began = time.monotonic()
    quiet = client.get(f"{at}?after={place}", headers={"Prefer": "wait=1"}).json()
    assert quiet["items"] == [] and quiet["next"] == place and time.monotonic() - began >= 1

    def speak():
        with record.open("a") as file:
            content = [{"type": "text", "text": "It is mended."}]
            file.write(json.dumps({"type": "assistant", "message": {"content": content}}) + "\n")

    later = threading.Timer(0.8, speak)
    later.start()
    began = time.monotonic()
    told = client.get(f"{at}?after={place}", headers=now).json()
    later.join()
    assert [each["text"] for each in told["items"]] == ["It is mended."]
    assert time.monotonic() - began < 10


def test_a_record_full_of_pictures_still_fills_a_page(client, home):
    at = f"/v1/sessions/here/claude/{OLD}"
    [record] = home.at.rglob(f"{OLD}.jsonl")
    picture = {"type": "image", "source": {"data": "x" * 900_000}}
    words = [{"type": "text", "text": "Look"}, picture]
    with record.open("a") as file:
        for _ in range(8):
            file.write(json.dumps({"type": "user", "message": {"content": words}}) + "\n")
    told = client.get(at).json()
    assert sum(each["kind"] == "user" for each in told["items"]) == 9 and told["start"] == 0
    with record.open("a") as file:
        file.write(json.dumps({"type": "user", "message": {"content": words[:1]}}) + "\n")
    told = client.get(f"{at}?after={told['next']}").json()
    assert [each["text"] for each in told["items"]] == ["Look"]


def test_only_records_that_changed_are_looked_at_again(client, control, home):
    first = listed(client)["sessions"]
    [cache] = home.at.rglob("abouts.cache")
    assert cache.stat().st_mode & 0o777 == 0o600
    ask = partial(control.sessions.ask, "here", "list")
    title = lambda: {each["id"]: each["title"] for each in ask()["sessions"]}  # noqa: E731
    cache.write_text(cache.read_text().replace("The door", "From the cache"))
    assert len(first) == len(title()) and title()[OLD] == "From the cache"
    [record] = home.at.rglob(f"{OLD}.jsonl")
    with record.open("a") as file:
        file.write(json.dumps({"type": "custom-title", "customTitle": "The gate"}) + "\n")
    assert title()[OLD] == "The gate"
    cache.write_text("not json")
    assert title()[OLD] == "The gate"


def _names(client):
    sessions = client.get("/v1/sessions").json()["sessions"]
    return {each["id"]: (each["category"], each["subject"]) for each in sessions}


def test_sessions_are_named_once_where_the_rules_say_so(client, control, home):
    listed(client)
    counted = []
    control.sessions.names.count = lambda *told: counted.append(told)
    answers = [
        {"number": 1, "category": "PATCH", "subject": "hinge of the door"},
        {"number": 2, "category": "GUESS", "subject": "no such category"},
        {"number": 9, "category": "PATCH", "subject": "no such session"},
    ]
    (home.bin / "report.json").write_text(json.dumps({"names": answers}))
    assert _names(client)[OLD] == ("", "") and not home.seen(), "nobody asked for names"
    conventions.change(conventions.Changed(rules=Rules(named=True)))
    settle(lambda: ("PATCH", "hinge of the door") in _names(client).values())
    assert sorted(_names(client).values())[0] == ("", "")
    [call] = home.seen()
    assert "The door" in call["stdin"] and "Mend the door" not in call["stdin"]
    assert call["argv"][call["argv"].index("--tools") + 1] == ""
    assert counted[0][2].out == 7
    # It is known from now on, also after a new start. What its owner says counts more.
    assert Names(lambda _: Rules())._kept == control.sessions.names._kept
    label = {"label": "0101 | ship | A new door"}
    assert client.put(f"/v1/sessions/here/claude/{OLD}/label", json=label).status_code == 204
    assert _names(client)[OLD] == ("SHIP", "A new door")
    label = {"label": "Just a door", "category": "AUDIT"}
    assert client.put(f"/v1/sessions/here/claude/{OLD}/label", json=label).status_code == 204
    assert _names(client)[OLD] == ("AUDIT", "")
    assert len(home.seen()) == 1


def test_a_session_is_named_again_by_what_was_written_in_it(client, home):
    listed(client)
    at = f"/v1/sessions/here/claude/{OLD}"
    wish = {"label": "Just a door", "is_pinned": True, "category": "AUDIT"}
    assert client.put(f"{at}/label", json=wish).status_code == 204
    answer = {"number": 1, "category": "PATCH", "subject": "hinge of the door"}
    (home.bin / "report.json").write_text(json.dumps({"names": [answer]}))
    assert client.post(f"{at}/name", json={}).status_code == 204
    told = client.get(at).json()["session"]
    assert (told["category"], told["subject"], told["label"]) == ("PATCH", "hinge of the door", "")
    assert told["is_pinned"] and "written" in home.seen()[0]["stdin"]
    assert client.post("/v1/sessions/nowhere/claude/x/name", json={}).status_code == 422


def test_what_goes_on_behind_is_told_until_it_ends(client, home):
    listed(client)
    [record] = home.at.rglob(f"{OLD}.jsonl")
    given = {"command": "make all", "description": "Build it", "run_in_background": True}

    def queued(prompt, kind, mode="prompt"):
        origin = {"kind": kind}
        return {"type": "queued_command", "prompt": prompt, "commandMode": mode, "origin": origin}

    use = {"type": "tool_use", "id": "b1", "name": "Bash", "input": given}
    note = (
        "<task-notification>\n<task-id>x</task-id>\n<tool-use-id>b1</tool-use-id>\n"
        "<status>failed</status>\n</task-notification>"
    )
    with record.open("a") as file:
        for each in (
            {"type": "assistant", "message": {"model": "m-1", "content": [use]}},
            {"type": "attachment", "attachment": queued("Also the roof", "human")},
            {"type": "attachment", "attachment": queued("I am a program", "peer")},
            {
                "type": "attachment",
                "attachment": queued(note, "task-notification", "task-notification"),
            },
        ):
            file.write(json.dumps(each) + "\n")
    items = client.get(f"/v1/sessions/here/claude/{OLD}").json()["items"]
    assert items[-3]["is_behind"] and items[-3]["text"] == "Build it"
    # Said while it worked, and no less said for that.
    assert (items[-2]["kind"], items[-2]["text"]) == ("user", "Also the roof")
    assert (items[-1]["kind"], items[-1]["id"], items[-1]["ok"]) == ("finished", "b1", False)


@pytest.mark.parametrize(
    ("mode", "is_allowed"), [("plan", False), ("edits", True), ("auto", False)]
)
def test_a_session_uses_chrome_only_when_its_owner_says_so(client, home, mode, is_allowed):
    listed(client)
    wish = {"text": "Look", "folder": home.folder, "mode": mode}
    client.post("/v1/sessions/here", json=wish)
    settle(lambda: home.seen())
    assert "--chrome" not in home.seen()[-1]["argv"]
    made = client.post("/v1/sessions/here", json=wish | {"chrome": True}).json()
    settle(lambda: len(home.seen()) > 1)
    argv = home.seen()[-1]["argv"]
    assert "--chrome" in argv and ("mcp__claude-in-chrome" in argv) == is_allowed
    assert "stop and ask the owner" in argv[argv.index("--append-system-prompt") + 1]
    one = f"/v1/sessions/here/claude/{made['id']}"
    settle(lambda: client.get(one).json()["session"])
    assert client.get(one).json()["session"]["uses_chrome"]


def test_only_claude_uses_chrome(client, home):
    listed(client)
    wish = {"text": "Look", "folder": home.folder, "provider": "codex", "chrome": True}
    assert client.post("/v1/sessions/here", json=wish).status_code == 422


def test_a_session_whose_work_is_merged_is_put_away_where_the_rules_say_so(
    client, control, monkeypatch
):
    at = f"/v1/sessions/here/claude/{OLD}"
    listed(client)
    merged = {"number": 4, "state": "merged"}
    monkeypatch.setattr("touchstone.control.sessions._told_of", lambda *_: merged)
    away = lambda: client.get(at).json()["session"]["is_archived"]  # noqa: E731
    assert not away()
    stowing = SimpleNamespace(stowed=True, named=False, read=lambda _: None)
    monkeypatch.setattr("touchstone.conventions.of", lambda _: stowing)
    monkeypatch.setattr("touchstone.control.archive._AFTER", -1)
    assert away()
    assert client.request("DELETE", f"{at}/archive", json={}).status_code == 204
    assert not away(), "its owner took it back"


def test_only_a_session_that_can_be_is_archived(client):
    assert (
        client.request("PUT", f"/v1/sessions/nowhere/claude/{OLD}/archive", json={}).status_code
        == 422
    )
    assert (
        client.request("PUT", f"/v1/sessions/here/other/{OLD}/archive", json={}).status_code == 422
    )


def test_a_file_goes_along_with_what_is_said(client, home):
    listed(client)
    file = {"content-type": "application/octet-stream"}
    sent = client.post("/v1/sent?name=../a door.png", content=b"picture", headers=file)
    assert sent.status_code == 201
    wish = {"text": "Like this", "files": [sent.json()["id"]], "folder": home.folder}
    made = client.post("/v1/sessions/here", json=wish)
    assert made.status_code == 201
    settle(lambda: home.seen())
    seen = home.seen()[-1]
    path = Path(seen["stdin"].split("\n")[-2])
    assert path.read_bytes() == b"picture" and path.name == "a-door.png"
    assert seen["argv"][seen["argv"].index("--add-dir") + 1] == str(path.parent)
    one = f"/v1/sessions/here/claude/{made.json()['id']}"
    settle(lambda: client.get(one).json()["items"])
    first = client.get(one).json()["items"][0]
    assert (first["text"], first["files"]) == ("Like this", ["a-door.png"])


def test_what_was_not_sent_cannot_go_along(client, home):
    listed(client)
    wish = {"files": ["0" * 32], "folder": home.folder}
    assert client.post("/v1/sessions/here", json=wish).status_code == 422
    assert client.post("/v1/sent?name=x", json={}).status_code == 415
    assert client.post("/v1/sessions/here", json={"folder": home.folder}).status_code == 422


def test_how_full_a_session_is(client, home):
    path = home.at / ".claude" / "projects" / "a" / f"{OLD}.jsonl"
    usage = {"input_tokens": 2, "cache_read_input_tokens": 900, "output_tokens": 98}
    told = {"type": "assistant", "message": {"model": "m-1", "usage": usage, "content": []}}
    with path.open("a") as handle:
        handle.write(json.dumps(told) + "\n")
    one = next(each for each in listed(client)["sessions"] if each["id"] == OLD)
    assert (one["context"], one["room"]) == (1000, 0)


def test_what_a_session_changed_is_told_line_by_line(client, home):
    at, folder = Path(home.folder), f"/v1/sessions/here/claude/{OLD}/changes"
    (at / "door.py").write_text("one\ntwo\nthree\n")
    (at / "gone.py").write_text("old\n")
    (at / "named.py").write_text("".join(f"line {n}\n" for n in range(9)))
    git(at, "add", ".")
    git(at, "commit", "-qm", "a door")
    told = client.get(folder).json()
    assert (told["branch"], told["base"], told["files"]) == ("main", "", [])

    git(at, "switch", "-qc", "feat/door")
    (at / "door.py").write_text("one\n2\nthree\n")
    git(at, "commit", "-qam", "mend it")
    git(at, "mv", "named.py", "other name.py")
    (at / "gone.py").unlink()
    (at / "new.py").write_text("-- a\n")
    (at / ".env").write_text("PASSWORD=x\n")
    (at / "picture.bin").write_bytes(b"\0\1")

    told = client.get(folder).json()
    assert (told["branch"], told["base"], told["more"]) == ("feat/door", "main", 0)
    assert told["commits"] == 1
    files = {each["path"]: each for each in told["files"]}
    assert {name: each["status"] for name, each in files.items()} == {
        ".env": "new",
        "door.py": "changed",
        "gone.py": "gone",
        "new.py": "new",
        "other name.py": "moved",
        "picture.bin": "new",
    }
    piece = {"old": 1, "new": 1, "head": "", "lines": [" one", "-two", "+2", " three"]}
    assert files["door.py"]["pieces"] == [piece]
    assert (files["door.py"]["added"], files["door.py"]["removed"]) == (1, 1)
    assert files["new.py"]["pieces"][0]["lines"] == ["+-- a"]
    assert files["other name.py"]["old"] == "named.py"
    assert files["picture.bin"]["is_binary"]
    # What may hold a secret is named, and no more.
    assert "PASSWORD" not in json.dumps(told)

    last = client.get(folder, params={"scope": "last"}).json()
    assert "door.py" not in {each["path"] for each in last["files"]}


def test_a_change_too_long_to_read_is_cut(client, home):
    (Path(home.folder) / "long.txt").write_text("x\n" * (there.LINES + 5))
    (file,) = client.get(f"/v1/sessions/here/claude/{OLD}/changes").json()["files"]
    assert file["is_cut"] and file["added"] == there.LINES + 5
    assert len(file["pieces"][0]["lines"]) == there.LINES


def test_reading_changes_runs_nothing_that_a_repository_names(client, home):
    at, mark = Path(home.folder), home.at / "ran"
    (at / "a.txt").write_text("a\n")
    (at / ".gitattributes").write_text("*.txt diff=odd\n")
    git(at, "add", ".")
    git(at, "commit", "-qm", "a")
    for name in ("diff.external", "diff.odd.command", "diff.odd.textconv", "core.fsmonitor"):
        git(at, "config", name, f"touch {mark};")
    (at / "a.txt").write_text("b\n")
    told = client.get(f"/v1/sessions/here/claude/{OLD}/changes").json()
    assert [each["path"] for each in told["files"]] == ["a.txt"]
    assert not mark.exists()


def test_sessions_are_found_by_what_was_said(client):
    def found(words):
        told = client.get("/v1/sessions/found", params={"words": words}).json()
        assert told["is_whole"] and not told["away"]
        return {each["id"]: [place["text"] for place in each["places"]] for each in told["found"]}

    assert found("DOOR mend") == {OLD: ["Mend the door"]}
    assert found("wall") == {CODEX: ["Paint the wall"]}
    # A command is not something that was said, and both words have to be.
    assert found("more") == found("door wall") == found("  ") == {}


def asked_by(client, home, *ask):
    listed(client)
    told = {"text": "ask " + json.dumps(ask), "folder": home.folder}
    id_ = client.post("/v1/sessions/here", json=told).json()["id"]
    place = f"/v1/sessions/here/claude/{id_}"
    settle(lambda: client.get(place).json()["asks"])
    return place, client.get(place).json()["asks"][0]


def last_said(client, place):
    settle(lambda: not client.get(place).json()["is_running"])
    return client.get(place).json()["items"][-1]["text"].removeprefix("done: ")


def test_a_session_asks_before_it_does_something_and_hears_the_answer(client, home):
    place, ask = asked_by(client, home, "Bash", {"command": "touch x"})
    assert (ask["kind"], ask["tool"], ask["text"]) == ("permission", "Bash", "touch x")
    assert ask["can_remember"]
    said = {"ask": ask["id"], "allow": True, "remember": True}
    assert client.post(f"{place}/answers", json=said).status_code == 204
    told = json.loads(last_said(client, place))
    assert (told["behavior"], told["updatedInput"]) == ("allow", {"command": "touch x"})
    # Only as long as it is open: nothing is written into the settings of the folder.
    assert [each["destination"] for each in told["updatedPermissions"]] == ["session"]
    # Whoever taps later than somebody else is told so.
    assert client.post(f"{place}/answers", json=said).status_code == 422


def test_a_question_of_a_session_is_answered_by_choosing(client, home):
    options = [{"label": "Red", "description": "Warm"}, {"label": "Blue", "description": ""}]
    question = {"question": "Which?", "header": "Colour", "options": options, "multiSelect": False}
    place, ask = asked_by(client, home, "AskUserQuestion", {"questions": [question]})
    assert ask["kind"] == "question" and ask["questions"][0]["options"][0]["about"] == "Warm"
    said = {"ask": ask["id"], "allow": True, "answers": {"Which?": "Blue"}}
    assert client.post(f"{place}/answers", json=said).status_code == 204
    told = json.loads(last_said(client, place))
    assert told["updatedInput"]["answers"] == {"Which?": "Blue"}


def test_a_plan_that_is_agreed_to_is_carried_out(client, home):
    place, ask = asked_by(client, home, "ExitPlanMode", {"plan": "1. Mend the door"})
    assert (ask["kind"], ask["text"]) == ("plan", "1. Mend the door")
    no = {"ask": ask["id"], "allow": False, "words": "Paint it first"}
    assert client.post(f"{place}/answers", json=no).status_code == 204
    assert json.loads(last_said(client, place))["message"] == "Paint it first"


def test_a_session_stays_open_for_what_is_said_next(client, home):
    listed(client)
    told = {"text": "take long", "folder": home.folder}
    id_ = client.post("/v1/sessions/here", json=told).json()["id"]
    place = f"/v1/sessions/here/claude/{id_}"
    settle(lambda: client.get(place).json()["items"])
    assert client.post(place, json={"text": "and this"}).status_code == 201
    settle(lambda: len(home.seen()) == 3 or home.seen()[-1]["stdin"].find("and this") > 0)
    assert client.post(place, json={"text": "once more"}).status_code == 201
    assert last_said(client, place) == "once more"
    # One program heard all of it.
    assert len({json.dumps(each["argv"]) for each in home.seen()}) == 1
    # Another effort needs another one, which goes on where the first stopped.
    assert client.post(place, json={"text": "harder", "effort": "max"}).status_code == 201
    assert last_said(client, place) == "harder"
    assert home.seen()[-1]["argv"][-2:] == ["--resume", id_]


def test_an_answer_is_read_while_it_is_written(client, home):
    listed(client)
    told = {"text": "slowly", "folder": home.folder}
    id_ = client.post("/v1/sessions/here", json=told).json()["id"]
    place, said, pieces, is_whole = f"/v1/sessions/here/claude/{id_}", "", 0, False
    with client.websocket_connect(f"{place}/flow", headers={"host": "localhost"}) as line:
        while not is_whole:
            told = line.receive_json()
            if "items" in told:
                continue
            assert told["from"] == len(said)
            said, pieces, is_whole = said + told["text"], pieces + 1, told["is_whole"]
        # And then it stands in the record, which comes on the same line.
        while not (told.get("items") and told["items"][-1]["text"] == said):
            told = line.receive_json()
        assert told["session"]["machine"] == "here"
    assert said == "done: slowly" and pieces > 1


def test_a_session_is_started_before_anything_is_said(client, home):
    listed(client)
    told = {"folder": home.folder, "mode": "plan"}
    for _ in range(2):
        assert client.post("/v1/sessions/here", json=told | {"ready": True}).status_code == 204
    assert client.post("/v1/sessions/here", json=told).status_code == 422
    assert home.seen() == []
    id_ = client.post("/v1/sessions/here", json=told | {"text": "one"}).json()["id"]
    place = f"/v1/sessions/here/claude/{id_}"
    assert last_said(client, place) == "one"
    # The one that was there already took it, and the next new one is another.
    assert client.post("/v1/sessions/here", json=told | {"text": "two"}).json()["id"] != id_
    assert client.post(place, json={"ready": True}).status_code == 204
    assert client.post(place, json={"text": "more"}).status_code == 201
    assert last_said(client, place) == "more"


def test_few_wait_to_be_used_and_none_pushes_out_a_session(client, home):
    listed(client)
    told = {"text": "one", "folder": home.folder}
    used = client.post("/v1/sessions/here", json=told).json()["id"]
    assert last_said(client, f"/v1/sessions/here/claude/{used}") == "one"
    for effort in ("low", "medium", "high", "max"):
        wish = {"folder": home.folder, "effort": effort, "ready": True}
        assert client.post("/v1/sessions/here", json=wish).status_code == 204

    def kept():
        places = (home.at / ".local/state/touchstone/sessions").glob("*.sock")
        return {place.stem for place in places}

    assert settle(lambda: len(kept()) == 3) and used in kept()


def test_what_was_said_elsewhere_is_known_to_the_next_turn(client, home):
    listed(client)
    told = {"text": "one", "folder": home.folder}
    id_ = client.post("/v1/sessions/here", json=told).json()["id"]
    place = f"/v1/sessions/here/claude/{id_}"
    assert last_said(client, place) == "one"
    later = time.time() + 60
    os.utime(home.at / ".claude" / "projects" / "a" / f"{id_}.jsonl", (later, later))
    assert client.post(place, json={"text": "two"}).status_code == 201
    assert last_said(client, place) == "two"
    assert "--resume" in home.seen()[-1]["argv"]


def recorded(home, *told):
    """Another session of Claude Code, with these lines in its record."""
    id_ = "44444444-4444-4444-8444-444444444444"
    cwd = {"cwd": home.folder}
    first = {"type": "user", "entrypoint": "cli", "message": {"content": "Go on"}} | cwd
    lines(home.at / ".claude/projects/a" / f"{id_}.jsonl", first, *(each | cwd for each in told))
    return f"/v1/sessions/here/claude/{id_}"


def called(id_, name, **given):
    call = {"type": "tool_use", "id": id_, "name": name, "input": given}
    return {"type": "assistant", "message": {"content": [call]}}


def came(id_, text="ok", **whole):
    block = {"type": "tool_result", "tool_use_id": id_, "content": text}
    return {"type": "user", "message": {"content": [block]}, "toolUseResult": whole}


def test_what_a_command_said_is_told_from_its_end(client, home):
    listed(client)
    long = "\n".join(f"\x1b[32mline {at}\x1b[0m" for at in range(900)) + "\n50%\r100%\n"
    place = recorded(
        home, called("t1", "Bash", command="pnpm test"), came("t1", stdout=long, stderr="")
    )
    told = client.get(f"{place}/uses/t1").json()
    assert (told["kind"], told["said"], told["is_going"]) == ("command", "pnpm test", False)
    assert told["answer"].endswith("line 899\n100%") and "\x1b" not in told["answer"]
    assert len(told["answer"].splitlines()) == 200 and told["cut"] > 0
    assert client.get(f"{place}/uses/t2").status_code == 422
    assert client.get(f"{place}/uses/t1%22").status_code == 422


def test_what_goes_on_has_no_answer_yet(client, home):
    listed(client)
    place = recorded(home, called("t1", "Bash", command="sleep 9"))
    told = client.get(f"{place}/uses/t1").json()
    assert (told["is_going"], told["answer"]) == (True, "")


def test_an_edit_is_told_line_by_line(client, home):
    listed(client)
    path = home.folder + "/a.py"
    patch = {"oldStart": 4, "newStart": 4, "lines": [" a", "-b", "+c"]}
    place = recorded(
        home,
        called("t1", "Edit", file_path=path, old_string="b", new_string="c"),
        came("t1", structuredPatch=[patch]),
        called("t2", "Write", file_path=path, content="one\ntwo"),
        came("t2", type="create", structuredPatch=[], content="one\ntwo"),
        called(
            "t3", "MultiEdit", file_path=path, edits=[{"old_string": "x\ny", "new_string": "x"}]
        ),
        called("t4", "Write", file_path=home.folder + "/.env", content="KEY=1"),
        came("t4", type="create", structuredPatch=[], content="KEY=1"),
    )
    [file] = client.get(f"{place}/uses/t1").json()["files"]
    assert (file["path"], file["added"], file["removed"]) == ("a.py", 1, 1)
    assert file["pieces"] == [{"old": 4, "new": 4, "head": "", "lines": [" a", "-b", "+c"]}]
    [file] = client.get(f"{place}/uses/t2").json()["files"]
    assert (file["status"], file["pieces"][0]["lines"]) == ("new", ["+one", "+two"])
    [file] = client.get(f"{place}/uses/t3").json()["files"]
    assert file["pieces"][0]["lines"] == [" x", "-y"]
    said = client.get(f"{place}/uses/t4")
    assert "KEY" not in said.text and said.json()["files"][0]["is_binary"]


def test_what_was_read_and_found_is_told(client, home):
    listed(client)
    path = home.folder + "/src/a.py"
    place = recorded(
        home,
        called("t1", "Read", file_path=path, offset=7),
        came("t1", file={"filePath": path, "content": "x\ny", "startLine": 7, "totalLines": 90}),
        called("t2", "Grep", pattern="cart"),
        came("t2", mode="content", filenames=[], content=f"{path}:7:a cart\n{path}:9:carts"),
        called("t3", "Glob", pattern="*.py"),
        came("t3", filenames=[path]),
        called("t4", "Grep", pattern="nothing"),
        came("t4", "No files found", mode="files_with_matches", filenames=[], numFiles=0),
    )
    told = client.get(f"{place}/uses/t1").json()
    assert (told["kind"], told["lines"], told["files"][0]["path"]) == ("read", 90, "src/a.py")
    assert told["files"][0]["pieces"][0] == {"old": 7, "new": 7, "head": "", "lines": [" x", " y"]}
    hits = client.get(f"{place}/uses/t2").json()["hits"]
    assert hits[0] == {"path": "src/a.py", "line": 7, "text": "a cart"} and len(hits) == 2
    assert client.get(f"{place}/uses/t3").json()["hits"][0]["path"] == "src/a.py"
    told = client.get(f"{place}/uses/t4").json()
    assert (told["hits"], told["answer"]) == ([], "No files found")


def test_what_another_agent_answered_is_told_also_when_it_came_later(client, home):
    listed(client)
    note = (
        "<task-notification><tool-use-id>t2</tool-use-id><status>completed</status>"
        "<result>Two places</result></task-notification>"
    )
    place = recorded(
        home,
        called("t1", "Agent", prompt="Look"),
        came("t1", "Found **it**"),
        called("t2", "Agent", prompt="Look again", run_in_background=True),
        came("t2", "Started", status="async_launched"),
        called("t3", "Agent", prompt="And again", run_in_background=True),
        came("t3", "Started", status="async_launched"),
        {"type": "user", "message": {"content": note}},
    )
    told = client.get(f"{place}/uses/t1").json()
    assert (told["kind"], told["said"], told["answer"]) == ("agent", "Look", "Found **it**")
    told = client.get(f"{place}/uses/t2").json()
    assert (told["answer"], told["is_going"]) == ("Two places", False)
    told = client.get(f"{place}/uses/t3").json()
    assert (told["answer"], told["is_going"]) == ("", True)


def test_what_codex_did_is_told_the_same_way(client, home):
    listed(client)
    diff = "@@ -1,2 +1,2 @@\n a\n-b\n+c\n"
    command = {"type": "CommandExecution", "id": "c1", "command": ["bash", "-lc", "ls | wc"]}
    command |= {"aggregated_output": "3\n", "exit_code": 0, "status": "completed"}
    change = {"type": "FileChange", "id": "c2", "status": "completed"}
    change["changes"] = {"a.py": {"type": "update", "unified_diff": diff, "move_path": None}}
    change["changes"]["b.py"] = {"type": "add", "content": "x\n"}
    plan = {"plan": [{"step": "One", "status": "completed"}, {"step": "Two", "status": "pending"}]}
    call = {"type": "function_call", "name": "update_plan", "arguments": json.dumps(plan)}
    lines(
        home.at / ".codex/sessions/2027/01/01" / f"rollout-x-{CODEX}.jsonl",
        {"type": "session_meta", "payload": {"cwd": home.folder, "originator": "cli"}},
        {"type": "event_msg", "payload": {"type": "item_completed", "item": command}},
        {"type": "event_msg", "payload": {"type": "item_completed", "item": change}},
        {"type": "response_item", "payload": call},
    )
    place = f"/v1/sessions/here/codex/{CODEX}"
    tools = client.get(place).json()["items"]
    assert [each["text"] for each in tools] == ["ls | wc", "a.py, b.py", ""]
    assert tools[2]["tool"] == "update_plan"
    told = client.get(f"{place}/uses/c1").json()
    assert (told["said"], told["answer"]) == ("ls | wc", "3")
    changed, new = client.get(f"{place}/uses/c2").json()["files"]
    assert changed["pieces"][0]["lines"] == [" a", "-b", "+c"]
    assert (new["status"], new["added"]) == ("new", 1)
    told = client.get(f"{place}/tasks").json()["tasks"]
    assert [(each["title"], each["state"]) for each in told] == [
        ("One", "done"),
        ("Two", "waiting"),
    ]


def test_the_tasks_of_an_agent_are_told_as_they_stand(client, home):
    listed(client)
    place = recorded(
        home,
        called("t0", "TaskCreate", subject="Old"),
        came("t0", task={"id": "1", "subject": "Old"}),
        called("t1", "TaskUpdate", taskId="1", status="completed"),
        called("t2", "TaskCreate", subject="Mend", activeForm="Mending"),
        came("t2", "Task #2 created successfully: Mend"),
        called("t3", "TaskCreate", subject="Paint"),
        came("t3", task={"id": "3", "subject": "Paint"}),
        called("t4", "TaskCreate", subject="Not this"),
        came("t4", task={"id": "4", "subject": "Not this"}),
        called("t5", "TaskUpdate", taskId="2", status="in_progress"),
        called("t6", "TaskUpdate", taskId="4", status="deleted"),
    )
    told = client.get(f"{place}/tasks").json()["tasks"]
    assert told == [
        {"title": "Mend", "now": "Mending", "state": "going"},
        {"title": "Paint", "now": "", "state": "waiting"},
    ]
    todos = [{"content": "All", "status": "completed", "activeForm": "Doing all"}]
    place = recorded(home, called("t1", "TodoWrite", todos=todos))
    assert client.get(f"{place}/tasks").json()["tasks"][0]["state"] == "done"
    assert client.get(f"/v1/sessions/here/claude/{OLD}/tasks").json()["tasks"] == []


def test_an_edit_that_asks_first_shows_what_it_would_do(client, home):
    path = Path(home.folder) / "a.py"
    path.write_text("".join(f"line {at}\n" for at in range(1, 30)))
    given = {"file_path": str(path), "old_string": "line 9", "new_string": "nine"}
    _, ask = asked_by(client, home, "Edit", given)
    [file] = ask["files"]
    assert (file["path"], file["added"], file["removed"]) == ("a.py", 1, 1)
    [piece] = file["pieces"]
    assert piece["old"] == 6 and piece["lines"][3:5] == ["-line 9", "+nine"]
    assert "given" not in ask
    assert client.get(f"/v1/sessions/here/claude/{OLD}").json()["asks"] == []


def test_all_of_a_record_is_read_in_large_pieces(client, home):
    listed(client)
    at = client.get(f"/v1/sessions/here/claude/{OLD}").json()["next"]
    told = client.get(f"/v1/sessions/here/claude/{OLD}?before={at}&far=1").json()
    assert told["start"] == 0 and told["items"][0]["text"] == "Mend the door"
