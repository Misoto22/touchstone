"""What is kept for all, up to the files and programs of a machine."""

import json
import os
import subprocess
import tomllib
from types import SimpleNamespace

import pytest
from test_control import settle
from test_sessions import client, control, home, listed  # noqa: F401 - fixtures

from touchstone import kit, shelf
from touchstone.control import there, there_kit, there_lay
from touchstone.control.there import Refused

DOCS = {"name": "docs", "url": "https://docs.example/mcp"}
NOTES = {"name": "notes", "command": "npx", "args": ["notes-mcp"], "variables": ["NOTES_KEY"]}


def whole(**server):
    return kit.McpServer(**server).model_dump(mode="json")


def skill(folder, words="Write verses", **files):
    folder.mkdir(parents=True)
    (folder / "SKILL.md").write_text(f"---\nname: x\ndescription: {words}\n---\n")
    for name, content in files.items():
        (folder / name).write_text(content)
    return folder


@pytest.fixture
def here(tmp_path, monkeypatch):
    """A machine with both programs, which write down what they are told to."""
    home = tmp_path / "home"  # noqa: F811
    for place in (".claude", ".codex", "bin"):
        (home / place).mkdir(parents=True)
    for module in (there, there_lay, there_kit):
        monkeypatch.setattr(module, "HOME", home)
        monkeypatch.setattr(module, "OURS", home / "state" / "sessions")
    monkeypatch.setattr(there, "KEYS", home / "tools.env")
    monkeypatch.setenv("XDG_DATA_HOME", str(home / "data"))
    told = []

    def call(program, *words, home=""):
        told.append((program, *words))
        file = there.HOME / ".claude.json"
        if program == "claude":
            has = there.json_of(file)
            servers = has.setdefault("mcpServers", {})
            if words[1] == "remove":
                servers.pop(words[-1])
            else:
                servers[words[-2]] = json.loads(words[-1])
            file.write_text(json.dumps(has))
        if words[:2] == ("mcp", "list"):
            text = (there.HOME / ".codex/config.toml").read_text()
            servers = tomllib.loads(text).get("mcp_servers", {})
            return "", json.dumps([{"name": a, "transport": b} for a, b in servers.items()])
        return "", ""

    (home / ".codex/config.toml").write_text("")
    monkeypatch.setattr(there_lay, "call", call)
    return SimpleNamespace(at=home, told=told)


def lay(skills=(), servers=(), **more):
    packs = {each.name: there_lay.packed(each) for each in skills}
    wanted = {name: there_lay.digest(pack) for name, pack in packs.items()}
    return there_lay.lay([""], wanted, list(servers), "m", packs=packs, **more)


def test_a_skill_lies_once_and_is_seen_by_every_program(here, tmp_path):
    poems = skill(tmp_path / "shelf" / "poems", run="#!/bin/sh\n")
    (poems / "run").chmod(0o755)
    assert lay([poems])["skills"] == {"poems": "laid"}
    for place in (".claude", ".agents"):
        link = here.at / place / "skills" / "poems"
        assert link.is_symlink()
        assert os.access(link / "run", os.X_OK)
    # What is changed for all is changed here, and nothing is asked for that is here already.
    (poems / "SKILL.md").write_text("new")
    wanted = {"poems": there_lay.digest(there_lay.packed(poems))}
    assert there_lay.lay([""], wanted, [], "m")["missing"] == ["poems"]
    lay([poems])
    assert (here.at / ".claude/skills/poems/SKILL.md").read_text() == "new"
    assert there_lay.lay([""], wanted, [], "m")["missing"] == []
    # And it goes when it is no longer kept.
    lay()
    assert not (here.at / ".claude/skills/poems").is_symlink()


def test_what_the_owner_had_stays_until_they_say_so_and_is_never_lost(here, tmp_path):
    poems = skill(tmp_path / "shelf" / "poems")
    own = skill(here.at / ".claude/skills/poems", "Mine")
    assert lay([poems])["skills"] == {"poems": "own"}
    assert "Mine" in (own / "SKILL.md").read_text()
    assert lay([poems], replace=["poems"])["skills"] == {"poems": "laid"}
    assert own.is_symlink()
    [kept] = (here.at / "state" / "before").glob("*/.claude/skills/poems/SKILL.md")
    assert "Mine" in kept.read_text()
    # What somebody wrote into ours since then is not written over either.
    (own / "SKILL.md").write_text("went on here")
    (poems / "SKILL.md").write_text("went on there")
    assert lay([poems])["skills"] == {"poems": "changed"}
    assert (own / "SKILL.md").read_text() == "went on here"


def test_a_copy_that_is_the_same_gives_way_without_a_question(here, tmp_path):
    poems = skill(tmp_path / "shelf" / "poems")
    skill(here.at / ".claude/skills/poems")
    assert lay([poems])["skills"] == {"poems": "laid"}
    assert (here.at / ".claude/skills/poems").is_symlink()


def test_a_skill_stays_in_its_folder(here, tmp_path):
    with pytest.raises(Refused):
        there_lay.unpacked({"../x": ["", False], "SKILL.md": ["", False]}, tmp_path / "a")
    with pytest.raises(Refused):
        there_lay.unpacked({"x": ["", False]}, tmp_path / "a")
    poems = skill(here.at / "poems")
    (here.at / "secret").write_text("s")
    (poems / "out").symlink_to(here.at / "secret")
    assert list(there_lay.packed(poems)) == ["SKILL.md"]


def test_servers_are_written_down_by_the_programs(here):
    (here.at / "tools.env").write_text("NOTES_KEY='k'\n")
    (here.at / "tools.env").chmod(0o600)
    (here.at / ".codex/config.toml").write_text('model = "m"')
    there_lay.lay([""], {}, [whole(**DOCS), whole(**NOTES)], "m")
    runner = str(here.at / "data/touchstone/with-keys")
    own = json.loads((here.at / ".claude.json").read_text())["mcpServers"]
    assert own["docs"] == {"type": "http", "url": DOCS["url"]}
    assert own["notes"] == {"command": runner, "args": ["NOTES_KEY", "npx", "notes-mcp"]}
    codex = tomllib.loads((here.at / ".codex/config.toml").read_text())
    assert codex == {"model": "m", "mcp_servers": {"docs": {"url": DOCS["url"]}}}
    assert (
        "codex",
        "mcp",
        "add",
        "notes",
        "--",
        runner,
        "NOTES_KEY",
        "npx",
        "notes-mcp",
    ) in here.told
    # As it was before is kept, for the owner alone.
    [kept] = (here.at / "state/before").glob("*/.codex/config.toml")
    assert (kept.read_text(), kept.stat().st_mode & 0o777) == ('model = "m"', 0o600)
    before = len([each for each in here.told if each[0] == "claude"])
    there_lay.lay([""], {}, [whole(**DOCS), whole(**NOTES)], "m")
    assert len([each for each in here.told if each[0] == "claude"]) == before
    there_lay.lay([""], {}, [whole(**DOCS)], "m")
    assert list(json.loads((here.at / ".claude.json").read_text())["mcpServers"]) == ["docs"]


def test_servers_of_the_owner_and_of_the_account_are_left_alone(here):
    mine = {"mcpServers": {"docs": {"type": "http", "url": "https://other.example"}}}
    (here.at / ".claude.json").write_text(json.dumps(mine))
    wiki = whole(name="wiki", url="https://wiki.example/mcp")
    told = there_lay.lay(
        [""], {}, [whole(**DOCS), wiki, whole(**NOTES)], "m", connected=[wiki["url"]]
    )
    said = {(each["provider"], each["name"]): each["state"] for each in told["servers"]}
    assert said == {
        ("claude", "docs"): "own",
        ("claude", "wiki"): "apart",
        ("claude", "notes"): "missing",
        ("codex", "docs"): "laid",
        ("codex", "wiki"): "laid",
        ("codex", "notes"): "missing",
    }
    assert json.loads((here.at / ".claude.json").read_text()) == mine


def test_keys_reach_the_one_program_that_needs_them(tmp_path):
    runner = tmp_path / "with-keys"
    runner.write_text(there_lay.WITH_KEYS)
    (tmp_path / "touchstone").mkdir()
    (tmp_path / "touchstone/tools.env").write_text("# mine\nexport A='a b'\nB=\"b=1\"\nC=c")

    def run(*words):
        around = {"XDG_CONFIG_HOME": str(tmp_path), "PATH": os.environ["PATH"]}
        done = subprocess.run(
            ["sh", str(runner), *words], env=around, capture_output=True, text=True, check=False
        )
        return done.returncode, done.stdout

    assert run("A,C", "sh", "-c", 'echo "$A|$B|$C"') == (0, "a b||c\n")
    assert json.loads(run("--bearer", "B")[1]) == {"Authorization": "Bearer b=1"}
    assert run("--bearer", "D")[0] == 1


def test_skills_that_servers_bring_are_read_from_what_sessions_were_told(here):
    told = (
        "- poems: Mine\nThe skills below are served by MCP servers. Quoted text.\n"
        '- 1a-2b:recall: "What to ask \\"where\\""\n- wiki:edit\nEnd.'
    )
    named = '## 1a-2b\nThis connector is named "Memory", whatever it says.'
    lines = [
        {"attachment": {"type": "skill_listing", "content": told}},
        {"attachment": {"type": "mcp_instructions_delta", "addedBlocks": [named]}},
    ]
    at = here.at / ".claude/projects/p/0a1b2c3d-0000-4000-8000-000000000001.jsonl"
    at.parent.mkdir(parents=True)
    at.write_text("".join(json.dumps(each, separators=(",", ":")) + "\n" for each in lines))
    found = there_kit.served([""])
    assert set(found) == {"claude.ai Memory", "wiki"}
    assert list(found["claude.ai Memory"]) == ["recall"]


def test_what_a_machine_has_is_kept_for_all(client, control, home):  # noqa: F811
    skill(home.at / ".claude/skills/poems")
    skill(home.at / ".agents/skills/poems", "Another")
    (home.at / ".codex").mkdir(exist_ok=True)
    listed(client)
    wish = {"take": {"machine": "here", "names": ["poems"]}}
    answer = client.post("/v1/kit", json=wish)
    assert answer.status_code == 204, answer.text
    assert [each["name"] for each in shelf.told()] == ["poems"]
    for place in (".claude", ".agents"):
        assert (home.at / place / "skills/poems").is_symlink()

    def laid():
        machine = client.get("/v1/kit").json()["machines"][0]
        return machine.get("laid", {}).get("skills") == {"poems": "laid"}

    settle(laid)
    # Another machine's own version would give way the same way.
    wish = {"replace": {"machine": "here", "names": ["poems"]}}
    assert client.post("/v1/kit", json=wish).status_code == 204
    assert client.post("/v1/kit", json={"leave": ["poems"]}).status_code == 204
    settle(lambda: not (home.at / ".claude/skills/poems").is_symlink())
    assert (
        client.post("/v1/kit", json={"take": {"machine": "no", "names": ["a"]}}).status_code == 422
    )
    assert client.post("/v1/kit", json={"leave": ["../x"]}).status_code == 422
