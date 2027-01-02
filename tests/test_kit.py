"""The shared MCP servers and the switches, up to what a program is really started with."""

import json

import pytest
from conftest import git
from pydantic import ValidationError
from test_control import settle
from test_sessions import OLD, client, control, home, lines, listed  # noqa: F401 - fixtures

from touchstone import kit, machine
from touchstone.config import ConfigError
from touchstone.control import there
from touchstone.kit import Change, Kit, McpServer, Switches, Turn

TRACKER = {"name": "tracker", "url": "https://tracker.example/mcp", "bearer": "TRACKER_TOKEN"}
FILES = {"name": "files", "command": "npx", "args": ["files-mcp"], "variables": ["FILES_KEY"]}


def put(**server):
    kit.change(Change(put=McpServer(**server)))


def turn(kind, *names, on, project=""):
    kit.change(Change(turn=Turn(kind=kind, names=names, on=on, project=project)))


@pytest.mark.parametrize(
    "server",
    [
        {"name": "both", "command": "x", "url": "https://x.example"},
        {"name": "none"},
        {"name": "touchstone", "command": "x"},
        {"name": "two words", "command": "x"},
        {"name": "key", "command": "x", "args": ["--token", "sk-abcdefgh12345678"]},
        {"name": "key", "url": "https://x.example/mcp?api_key=abc"},
        {"name": "key", "url": "https://me:pass@x.example/mcp"},
        {"name": "key", "url": "https://x.example/mcp", "bearer": "sk-not-a-name"},
        {"name": "odd", "url": "https://x.example/mcp", "args": ["x"]},
    ],
)
def test_a_server_is_one_thing_and_holds_no_key(server):
    with pytest.raises(ValidationError):
        McpServer(**server)


def test_the_nearest_switch_counts():
    put(**TRACKER)
    turn("servers", "tracker", on=False)
    turn("skills", "poems", "songs", on=False)
    turn("servers", "tracker", on=True, project="door")
    turn("skills", "songs", on=True)
    near = kit.load().given("door", Switches(skills={"poems": True}))
    assert near["switches"] == {"servers": {"tracker": True}, "skills": {"poems": False}}
    assert near["own"] == {"servers": {}, "skills": {"poems": True}}
    assert kit.load().given("wall", None)["switches"]["servers"] == {"tracker": False}
    # Nothing of its own is left, and so it is as everywhere.
    turn("servers", "tracker", on=None, project="door")
    assert kit.load().projects == {}


def test_a_server_keeps_its_switches_under_a_new_name_and_takes_them_along():
    put(**TRACKER)
    turn("servers", "tracker", on=False)
    with pytest.raises(ConfigError, match="already"):
        put(**TRACKER)
    kit.change(Change(put=McpServer(**TRACKER | {"name": "issues"}), was="tracker"))
    assert kit.load().usual.servers == {"issues": False}
    kit.change(Change(remove="issues"))
    assert kit.load() == Kit()
    with pytest.raises(ConfigError, match="no such server"):
        kit.change(Change(remove="issues"))


def test_a_repository_of_the_settings_takes_no_keys_along():
    put(**TRACKER)
    folder = machine.settings_directory()
    for name in ("tools.env", "google.json", "machines.toml", "skills/poems/SKILL.md"):
        (folder / name).parent.mkdir(parents=True, exist_ok=True)
        (folder / name).write_text("x")
    git(folder, "init", "--quiet")
    git(folder, "add", "--all")
    kept = git(folder, "diff", "--cached", "--name-only").split()
    assert kept == [".gitignore", "kit.json", "machines.toml", "skills/poems/SKILL.md"]


def worn(provider, home, own=None, before=None):  # noqa: F811
    given = kit.load().given("", own)
    return there.equipped(provider, given, "", home.folder, before)


@pytest.fixture
def here(home, monkeypatch):  # noqa: F811
    """`there.py` as it is on a machine, whose home is the one of the test."""
    monkeypatch.setattr(there, "HOME", home.at)
    monkeypatch.setattr(there, "OURS", home.at / "sessions")
    monkeypatch.setattr(there, "KEYS", home.at / "tools.env")
    (home.at / "tools.env").write_text("# mine\nexport TRACKER_TOKEN='t-1'\nFILES_KEY=f-1\n")
    (home.at / "tools.env").chmod(0o600)
    return home


def test_claude_code_gets_the_names_of_keys_and_their_values_apart(here):
    put(**TRACKER)
    put(**FILES)
    turn("servers", "mail of mine", on=False)
    turn("skills", "poems", on=False)
    made = worn("claude", here)
    assert made["servers"]["tracker"] == {
        "type": "http",
        "url": "https://tracker.example/mcp",
        "headers": {"Authorization": "Bearer ${TRACKER_TOKEN}"},
    }
    assert made["servers"]["files"]["env"] == {"FILES_KEY": "${FILES_KEY}"}
    assert made["settings"] == {
        "deniedMcpServers": [{"serverName": "mail of mine"}],
        "skillOverrides": {"poems": "off"},
    }
    assert made["env"] == {"TRACKER_TOKEN": "t-1", "FILES_KEY": "f-1"}
    assert "t-1" not in json.dumps(made["servers"])


def test_codex_is_told_only_of_servers_that_it_has(here):
    (here.at / ".codex" / "config.toml").write_text(
        '[mcp_servers.mine]\ncommand = "x"\n[[skills.config]]\nname = "old"\nenabled = false\n'
    )
    put(**TRACKER)
    turn("servers", "mine", "claude.ai Mail", "nowhere", on=False)
    turn("skills", "poems", on=False)
    settings = worn("codex", here)["settings"]
    assert settings == {
        "mcp_servers.tracker.url": '"https://tracker.example/mcp"',
        "mcp_servers.tracker.bearer_token_env_var": '"TRACKER_TOKEN"',
        "mcp_servers.mine.enabled": "false",
        "skills.config": '[{name="old",enabled=false},{name="poems",enabled=false}]',
    }


def test_what_cannot_work_here_or_is_there_already_stays_out(here):
    put(**TRACKER)
    put(**FILES)
    (here.at / ".claude.json").write_text(
        json.dumps({"mcpServers": {"files": {"command": "own", "env": {"FILES_KEY": "secret"}}}})
    )
    assert list(worn("claude", here)["servers"]) == ["tracker"]
    # The account brings this one along, with its login.
    met = [{"name": "claude.ai Tracker", "url": TRACKER["url"]}]
    there.OURS.mkdir(parents=True, exist_ok=True)
    (there.OURS / "met.cache").write_text(json.dumps({"servers": met}))
    assert worn("claude", here)["servers"] == {}
    assert "mcp_servers.tracker.url" in worn("codex", here)["settings"]
    (there.OURS / "met.cache").unlink()
    # Others could read the keys, and so nobody takes them from there.
    (here.at / "tools.env").chmod(0o644)
    made = worn("claude", here)
    assert (made["servers"], made["mark"]) == ({}, "")


def test_what_was_chosen_for_a_session_holds_until_something_else_is(here):
    before = {"servers": {}, "skills": {"poems": False}}
    assert worn("claude", here, before=before)["settings"]["skillOverrides"] == {"poems": "off"}
    made = worn("claude", here, own=Switches(), before=before)
    assert (made["settings"], made["mark"]) == ({}, "")


def test_a_session_begins_with_them_and_begins_anew_when_they_change(client, control, home):  # noqa: F811
    listed(client)
    put(name="docs", url="https://docs.example/mcp")
    turn("skills", "poems", on=False, project="project")

    def say(text, **more):
        wish = {"text": text, "mode": "auto"} | more
        assert client.post(f"/v1/sessions/here/claude/{OLD}", json=wish).status_code < 300
        settle(lambda: text in [each["stdin"] for each in home.seen()])
        settle(lambda: not any(each["is_running"] for each in listed(client)["sessions"]))
        command = [each for each in home.seen() if each["stdin"] == text][-1]["argv"]
        option = dict(zip(command, [*command[1:], ""], strict=True))
        denied = json.loads(option["--settings"])
        return (
            list(json.loads(option["--mcp-config"])["mcpServers"])
            if "--mcp-config" in option
            else [],
            denied.get("skillOverrides"),
            denied.get("deniedMcpServers"),
        )

    assert say("one") == (["docs"], {"poems": "off"}, None)
    own = {"servers": {"docs": False}, "skills": {"poems": True}}
    off = ([], None, [{"serverName": "docs"}])
    assert say("two", switches=own) == off

    def kept():
        control.sessions.look(0)
        return [each["switches"] for each in listed(client)["sessions"] if each["id"] == OLD] == [
            own
        ]

    settle(kept)
    assert say("three") == off


def test_a_machine_tells_what_it_has_and_no_key(client, control, home):  # noqa: F811
    lines(
        home.at / ".claude" / "projects" / "a" / f"{OLD}.jsonl",
        {"type": "user", "cwd": home.folder, "message": {"content": "x"}},
        {"message": {"content": [use("Skill", {"skill": "poems"})]}},
        {"message": {"content": [use("mcp__notes__find", {})]}},
        # A list of what there is, which is no use of it.
        {"tools": [{"name": "mcp__notes__find"}]},
        {"message": {"content": "<command-name>/poems</command-name>"}},
    )
    # The program writes them without a space.
    record = home.at / ".claude" / "projects" / "a" / f"{OLD}.jsonl"
    record.write_text(record.read_text().replace('": ', '":').replace(', "', ',"'))
    own = {
        "notes": {
            "url": "https://n.example/mcp?key=hidden",
            "headers": {"Authorization": "hidden"},
        },
        "disk": {
            "command": "/opt/disk",
            "args": ["--token", "hidden", "-y"],
            "env": {"K": "hidden"},
        },
    }
    (home.at / ".claude.json").write_text(json.dumps({"mcpServers": own}))
    (home.at / ".codex" / "config.toml").write_text('[mcp_servers.disk]\ncommand = "disk"\n')
    for place in (".claude", ".agents"):
        skill = home.at / place / "skills" / "poems"
        skill.mkdir(parents=True)
        (skill / "SKILL.md").write_text(
            "---\nname: poems\ndescription: >\n  Write\n  verses\n---\n"
        )
    wish = {"put": TRACKER}
    assert client.post("/v1/kit", json=wish).status_code == 204
    listed(client)
    begun = client.post("/v1/sessions/here", json={"text": "hello", "folder": home.folder})
    assert begun.status_code == 201, begun.text
    settle(lambda: any("servers" in json.loads(p.read_text()) for p in there_state(home)))

    def told():
        return client.get("/v1/kit").json()["machines"][0]

    control.sessions.look_at_kit()
    settle(lambda: "notes" in told().get("states", ()))
    machine = told()
    assert "hidden" not in json.dumps(machine)
    found = {(each["provider"], each["name"]): each for each in machine["servers"]}
    assert set(found) == {
        ("claude", "notes"),
        ("claude", "disk"),
        ("codex", "disk"),
        ("claude", "claude.ai Mail"),
    }
    notes, disk = found["claude", "notes"], found["claude", "disk"]
    assert (notes["line"], notes["state"], notes["uses"]) == (
        "https://n.example/mcp",
        "needs-auth",
        1,
    )
    assert (disk["line"], disk["is_whole"], disk["variables"]) == (
        "disk --token … -y",
        False,
        ["K"],
    )
    mail = found["claude", "claude.ai Mail"]
    assert (mail["line"], mail["title"], mail["tools"], mail["state"]) == (
        "https://mail.example/mcp",
        "Mail",
        2,
        "connected",
    )
    # The first one cannot be shown.
    assert mail["icon"] == "data:image/png;base64,aWNvbg=="
    [poems] = machine["skills"]
    assert (poems["about"], poems["providers"], poems["uses"]) == (
        "Write verses",
        ["claude", "codex"],
        2,
    )
    assert machine["missing"] == ["TRACKER_TOKEN"]
    assert machine["is_counted"] is True


def use(name, given):
    return {"type": "tool_use", "id": "t1", "name": name, "input": given}


def there_state(home):  # noqa: F811
    return (home.at / ".local" / "state" / "touchstone" / "sessions").glob("*.commands")


def test_switches_are_for_projects_that_there_are(client):  # noqa: F811
    wish = {"turn": {"kind": "skills", "names": ["poems"], "on": False, "project": "nowhere"}}
    assert client.post("/v1/kit", json=wish).status_code == 422
    assert client.post("/v1/kit", json={}).status_code == 422
