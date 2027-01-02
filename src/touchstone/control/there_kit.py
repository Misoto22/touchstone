"""Runs on each machine after `there.py`, as a part of it: which MCP servers and skills are there.

It tells names, addresses and the names of variables. What a program keeps of keys stays there, and
so do words of a command that may be one.
"""

import hashlib
import json
import os
import re
import shutil
import subprocess
import threading
import time
import urllib.request
from pathlib import Path
from urllib.parse import urlsplit

from touchstone.control.there import (
    DEEDS,
    HOME,
    OURS,
    PATHS,
    claude_files,
    claude_home,
    claude_servers,
    codex_settings,
    json_of,
    variables,
)

#: Days of use that are counted, and seconds that one look may take. The rest is for the next one.
DAYS, WHILE = 90, 15
#: Seconds for which it holds what Claude Code said of its servers, and seconds it may take.
MET, MEETING = 600, 14
#: Bytes of a picture that is passed on, and sessions that are looked through for served skills.
PICTURE, SESSIONS = 60_000, 30
#: Letters of what a skill is for.
ABOUT = 300
#: How Claude Code writes down that a skill or a server was used, by the agent or by its owner: what
#: is looked for, where its name ends, and what stands before it. Lists of tools have names as well.
CALL = re.compile(rb'"type":"tool_use","id":"[^"]{1,80}",$')
MARKS = (
    (b'"name":"Skill","input":{"skill":"', b'"', CALL),
    (b'"name":"mcp__', b"__", CALL),
    (b"<command-name>/", b"<", None),
)
#: A word of a command that says no more than what is run.
HARMLESS = re.compile(r"[@\w./:+-]{1,120}")
LONG = re.compile(r"(?=[\w+/=-]*\d)[\w+/=-]{24,}")


def line_of(server):
    """What it runs or where it answers, without anything that may be a key."""
    if server.get("url"):
        at = urlsplit(str(server["url"]))
        return at.scheme + "://" + (at.netloc.rpartition("@")[2]) + at.path
    words, hides = [Path(str(server.get("command") or "")).name], False
    for word in map(str, server.get("args") or ()):
        is_plain = HARMLESS.fullmatch(word) and not LONG.search(word) and not hides
        words.append(word if is_plain else "…")
        hides = word.startswith("-") and bool(re.search(r"(?i)key|token|secret|pass|auth", word))
    return " ".join(words)


def shape(name, server, provider, **more):
    """One that a program has by itself, and what the shared list needs to take it over."""
    url = str(server.get("url") or "")
    headers = list(server.get("headers") or server.get("http_headers") or ())
    headers += list(server.get("env_http_headers") or ())
    return dict(
        name=name,
        provider=provider,
        line=line_of(server),
        is_remote=bool(url),
        command="" if url else str(server.get("command") or ""),
        args=[] if url else line_of(server).split(" ")[1:],
        # It can be taken over as it is written here only where nothing had to be left out.
        is_whole="…" not in line_of(server) and "?" not in url and "@" not in urlsplit(url).netloc,
        variables=sorted({*(server.get("env") or {}), *(server.get("env_vars") or ())}),
        bearer=str(server.get("bearer_token_env_var") or ""),
        has_login=any(each.lower() == "authorization" for each in headers),
        is_off=server.get("enabled") is False,
        **more,
    )


def met(again=False):
    """What Claude Code says of all its servers, those of the account too: how each stands,
    what it is called and which picture it has. It starts for this, and no model is
    asked anything."""
    store, program = OURS / "met.cache", shutil.which("claude", path=os.pathsep.join(
        [os.environ.get("PATH", ""), *PATHS]
    ))  # fmt: skip
    kept = json_of(store)
    if not program or (not again and time.time() - kept.get("at", 0) < MET):
        return kept.get("servers") or []
    words = ["-p", "--verbose", "--input-format", "stream-json", "--output-format", "stream-json"]
    words += ["--settings", '{"disableAllHooks":true}']
    try:
        talk = subprocess.Popen(
            [program, *words], cwd=str(HOME), text=True, errors="replace",
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
        )  # fmt: skip
    except OSError:
        return kept.get("servers") or []
    end = threading.Timer(MEETING, talk.kill)
    end.start()

    def ask(what):
        request = {"type": "control_request", "request_id": what, "request": {"subtype": what}}
        talk.stdin.write(json.dumps(request) + "\n")
        talk.stdin.flush()

    servers = []
    try:
        ask("initialize")
        for line in talk.stdout:
            try:
                said = json.loads(line).get("response") or {}
            except ValueError:
                continue
            if said.get("request_id") == "mcp_status":
                servers = (said.get("response") or {}).get("mcpServers") or []
                if all(each.get("status") != "pending" for each in servers):
                    break
            if said:
                # They are still being reached, each in its own time.
                time.sleep(1)
                ask("mcp_status")
    except (OSError, ValueError):
        pass
    finally:
        end.cancel()
        talk.kill()
        talk.wait()
    if servers:
        kept = {"at": time.time(), "servers": [introduced(each) for each in servers]}
        kept["codex"] = met_by_codex()
        fresh = store.with_suffix("." + str(os.getpid()))
        fresh.parent.mkdir(parents=True, exist_ok=True)
        fresh.write_text(json.dumps(kept))
        fresh.replace(store)
    return kept.get("servers") or []


#: How Codex says that somebody has to sign in, in the words of Claude Code.
AUTH = {"not_logged_in": "needs-auth", "o_auth": "connected", "bearer_token": "connected"}


def met_by_codex():
    """How its servers with an address stand. It says so of no others."""
    program = shutil.which("codex", path=os.pathsep.join([os.environ.get("PATH", ""), *PATHS]))
    try:
        said = subprocess.run(
            [program or "codex", "mcp", "list", "--json"], cwd=str(HOME), timeout=10,
            stdin=subprocess.DEVNULL, capture_output=True,
        ).stdout  # fmt: skip
        return {
            str(each["name"]): AUTH.get(each.get("auth_status"), "") for each in json.loads(said)
        }
    except (OSError, ValueError, KeyError, TypeError, subprocess.TimeoutExpired):
        return {}


def introduced(each):
    about, config = each.get("serverInfo") or {}, each.get("config") or {}
    pictures = [str(one.get("src") or "") for one in about.get("icons") or ()]
    fits = [src for src in pictures if src.startswith("data:image/png;base64,")]
    fits += [src for src in pictures if src.startswith("https://") and src.endswith(".png")]
    return {
        "name": str(each.get("name") or ""),
        "title": str(about.get("title") or "")[:80],
        "icon": next((src for src in fits if len(src) < PICTURE), ""),
        "url": line_of(config) if config.get("url") else "",
        "state": str(each.get("status") or ""),
        "tools": len(each.get("tools") or ()),
    }


def served(homes):
    """Skills that come with a server, as sessions were last told of them, by the server's name."""
    files = []
    for path, _home in claude_files(homes):
        try:
            files.append((path.stat().st_mtime, path))
        except OSError:
            continue
    found, names = {}, {}
    for _changed, path in sorted(files, reverse=True)[:SESSIONS]:
        told = {}
        try:
            with open(path, "rb") as file:
                # They are told at its beginning, and again after much was left out.
                for line in file:
                    if b'"skill_listing"' in line or b'"mcp_instructions_delta"' in line:
                        about = json.loads(line).get("attachment") or {}
                        if about.get("type") == "skill_listing":
                            told.update(listed_skills(str(about.get("content") or "")))
                        for block in about.get("addedBlocks") or ():
                            # The app of Claude calls a connector by a number.
                            called = re.match(
                                r'## (\S+)\nThis connector is named "([^"]+)"', str(block)
                            )
                            if called:
                                names.setdefault(called[1], "claude.ai " + called[2])
        except (OSError, ValueError, AttributeError):
            continue
        for (server, name), about in told.items():
            found.setdefault(server, {}).setdefault(name, about)
    return {names.get(server, server): skills for server, skills in found.items()}


def listed_skills(content):
    """Those that the listing says are served by servers, for it names all the others as well."""
    _, _, mine = content.partition("served by MCP servers")
    lines = re.findall(r'^- ([\w. -]+):([\w.-]+)(?:: "(.*)")?$', mine, re.MULTILINE)
    return {(server, name): about[:ABOUT] for server, name, about in lines}


def asked_for_skills(url):
    """What a server without a login says itself about the skills that it has."""
    head = {"Content-Type": "application/json", "Accept": "application/json, text/event-stream"}
    about = {"protocolVersion": "2025-06-18", "capabilities": {}}
    about["clientInfo"] = {"name": "touchstone", "version": "1"}
    found = {}
    try:
        for method, given in (("initialize", about), ("resources/list", {})):
            body = json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": given})
            request = urllib.request.Request(url, body.encode(), head)
            with urllib.request.urlopen(request, timeout=4) as answer:
                text = answer.read(2_000_000).decode(errors="replace")
                session = answer.headers.get("mcp-session-id")
            if session:
                head["mcp-session-id"] = session
            found = json.loads(text.rpartition("data: ")[2]).get("result") or {}
    except (OSError, ValueError):
        return {}
    skills = {}
    for each in found.get("resources") or ():
        name = re.fullmatch(r"skill://(?:.+/)?([^/]+)/SKILL\.md", str(each.get("uri") or ""))
        if name:
            skills[name[1]] = str(each.get("description") or "")[:ABOUT]
    return skills


def servers_of(homes, again=False):
    found = []
    for home in homes:
        for name, server in claude_servers(home, "").items():
            found.append(shape(name, server, "claude", state=""))
    for name, server in (codex_settings().get("mcp_servers") or {}).items():
        found.append(shape(name, server, "codex", state=""))
    known = {(each["provider"], each["name"]): each for each in found}
    states, brought = seen(), served(homes)
    about = {each["name"]: each for each in met(again)}
    by_codex = json_of(OURS / "met.cache").get("codex") or {}
    states.update((name, each["state"]) for name, each in about.items())
    for name, state in states.items():
        mine = known.get(("claude", name))
        if mine:
            mine["state"] = state
        elif name.startswith("claude.ai "):
            # A connector of the account, which no file here names.
            config = {"url": about.get(name, {}).get("url", "")}
            known["claude", name] = shape(name, config, "claude", state=state)
    for each in known.values():
        if each["provider"] == "codex":
            each["state"] = by_codex.get(each["name"], "")
        more = about.get(each["name"], {}) if each["provider"] == "claude" else {}
        skills = dict(brought.get(each["name"], {})) if each["provider"] == "claude" else {}
        is_open = each["is_remote"] and not each["has_login"] and each["state"] == "connected"
        if is_open and not each["name"].startswith("claude.ai "):
            skills.update(asked_for_skills(each["line"]))
        each.update(
            title=more.get("title", ""), icon=more.get("icon", ""), tools=more.get("tools", 0),
            skills=[{"name": name, "about": skills[name]} for name in sorted(skills)],
        )  # fmt: skip
    return list(known.values()), states


def seen():
    """How each server stood when Claude Code was last started here."""
    told, newest = {}, sorted(OURS.glob("*.commands"), key=lambda path: path.stat().st_mtime)
    for path in newest:
        for each in json_of(path).get("servers") or ():
            told[str(each.get("name") or "")] = str(each.get("status") or "")
    return told


def skill_folders(provider, home="", folder=""):
    """Every skill that the owner or the project put there, by its name."""
    if provider == "claude":
        places = [claude_home(home) / "skills"]
        places += [Path(folder) / ".claude" / "skills"] if folder else []
    else:
        places = [HOME / ".codex" / "skills", HOME / ".agents" / "skills"]
        places += [Path(folder) / ".agents" / "skills"] if folder else []
    found = {}
    for place in places:
        for path in sorted(place.glob("*/SKILL.md")):
            found.setdefault(path.parent.name, []).append(path)
    return found


def head_of(path):
    """What a skill is for, in the first words of its file."""
    try:
        with open(path, errors="replace") as file:
            text = file.read(12_000)
    except OSError:
        return ""
    head = re.match(r"---\s*\n(.*?)\n---", text, re.DOTALL)
    found = re.search(
        r"^description:[ \t]*(.*(?:\n[ \t]+.*)*)", head[1] if head else "", re.MULTILINE
    )
    words = re.sub(r"^[>|][+-]?\s", "", found[1].strip()) if found else ""
    return " ".join(words.strip("\"'").split())[:ABOUT]


def skills_of(homes, used):
    found = {}
    own = json_of(claude_home("") / "settings.json").get("skillOverrides") or {}
    for provider, home in [*(("claude", home) for home in homes), ("codex", "")]:
        for name, paths in skill_folders(provider, home).items():
            one = found.setdefault(
                name,
                {"name": name, "about": head_of(paths[0]), "providers": [], "uses": None}
                | {"last": None, "is_off": own.get(name) == "off", "versions": 0}
                | {"kept_by": "", "where": set()},
            )
            for path in paths:
                one["where"].add(content_of_head(path))
                real = path.parent.resolve()
                if not any(real.parent == place.resolve() for place in usual_places(homes)):
                    # It is a link to where something else keeps it up to date.
                    one["kept_by"] = str(real).replace(str(HOME), "~", 1)
            if provider not in one["providers"]:
                one["providers"].append(provider)
            if provider == "claude":
                # Codex does not write down which skills it used.
                one["uses"], one["last"] = used.get(name, (0, None))
    for each in found.values():
        each["versions"] = len(each.pop("where"))
    return sorted(found.values(), key=lambda each: each["name"])


def usual_places(homes):
    places = [claude_home(home) / "skills" for home in homes]
    return [*places, HOME / ".codex" / "skills", HOME / ".agents" / "skills"]


def content_of_head(path):
    try:
        return hashlib.sha256(path.read_bytes()).hexdigest()
    except OSError:
        return ""


def count(homes):
    """How often each was used lately, and when last. Only what is new since then is read."""
    store, start, now = OURS / "kit.cache", time.monotonic(), time.time()
    before, kept, is_whole = json_of(store), {}, True
    files = []
    for path, _home in claude_files(homes):
        try:
            about = path.stat()
        except OSError:
            continue
        if now - about.st_mtime < DAYS * 86_400:
            files.append((about.st_mtime, about.st_size, path))
    # The latest say the most, when there is no time for all of them.
    for changed, size, path in sorted(files, reverse=True):
        read, used = before.get(str(path)) or (0, {})
        if read > size:
            read, used = 0, {}
        if read < size:
            if time.monotonic() - start > WHILE:
                is_whole = False
                if read:
                    kept[str(path)] = [read, used]
                continue
            read, used = more(path, read, dict(used), changed)
        kept[str(path)] = [read, used]
    OURS.mkdir(parents=True, exist_ok=True)
    fresh = store.with_suffix("." + str(os.getpid()))
    fresh.touch(mode=0o600)
    fresh.write_text(json.dumps(kept))
    fresh.replace(store)
    found = {}
    for _read, used in kept.values():
        for name, (times, last) in used.items():
            had = found.get(name, (0, 0))
            found[name] = (had[0] + times, max(had[1], last))
    return found, is_whole


def more(path, read, used, changed):
    """What was written since, up to its last whole line."""
    try:
        with open(path, "rb") as file:
            file.seek(read)
            text = file.read()
    except OSError:
        return read, used
    text = text[: text.rfind(b"\n") + 1]
    for mark, end, before in MARKS:
        at = text.find(mark)
        while at >= 0:
            begins = at + len(mark)
            name = text[begins : text.find(end, begins, begins + 130)].decode(errors="replace")
            if name and (before is None or before.search(text[max(0, at - 120) : at])):
                name = "mcp " + name if mark.endswith(b"mcp__") else name
                used[name] = [used.get(name, (0, 0))[0] + 1, changed]
            at = text.find(mark, begins)
    return read + len(text), used


def kit(homes, wanted=(), again=False, **_):
    used, is_whole = count(homes)
    servers, states = servers_of(homes, again)
    for each in servers:
        # In the name of a tool, everything else is a low line.
        name = "mcp " + re.sub(r"[^A-Za-z0-9_-]", "_", each["name"])
        # The app of Claude calls the connectors of an account by other names.
        is_known = each["provider"] == "claude" and not each["name"].startswith("claude.ai ")
        each["uses"], each["last"] = used.get(name, (0, None)) if is_known else (None, None)
    there, laid = variables(), json_of(OURS.parent / "laid.json")
    return {
        "mark": laid.get("mark", ""),
        "laid": laid.get("told") or {"skills": {}, "servers": []},
        "servers": servers,
        "skills": skills_of(homes, used),
        "states": states,
        # Of the shared ones: what the owner still has to lay down here.
        "missing": [name for name in wanted if not there.get(name)],
        "is_counted": is_whole,
    }


DEEDS["kit"] = kit
