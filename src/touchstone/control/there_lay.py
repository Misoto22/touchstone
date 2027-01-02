"""Runs on each machine after `there.py`, as a part of it: lays down what Touchstone keeps for all.

Skills lie here once and are linked from where each program looks for them. MCP servers are written
down by the programs themselves. What the owner had under the same name stays as it is, until they
say that it may go, and then it is moved aside and not deleted.
"""

import base64
import fcntl
import hashlib
import json
import os
import shlex
import shutil
import subprocess
import time
from pathlib import Path

from touchstone.control.there import (
    DEEDS,
    HOME,
    OURS,
    PATHS,
    Refused,
    claude_home,
    json_of,
    variables,
    wants,
)

#: What one skill may be: files and bytes.
FILES, BYTES = 600, 12_000_000
#: What is made anew wherever it is needed.
NOT_OURS = {".git", "__pycache__", "node_modules", ".venv", ".DS_Store"}

WITH_KEYS = r"""#!/bin/sh
# Gives one program the keys it needs from the file of this machine, which no other list shows.
# with-keys NAME,NAME command…   or   with-keys --bearer NAME
bearer=; [ "$1" = --bearer ] && { bearer=1; shift; }
names=$1; shift
file=${XDG_CONFIG_HOME:-$HOME/.config}/touchstone/tools.env
while IFS= read -r line || [ -n "$line" ]; do
  line=${line#export }; name=${line%%=*}; value=${line#*=}
  case ",$names," in *",$name,"*) ;; *) continue ;; esac
  case $value in
    \'*\') value=${value#\'}; value=${value%\'} ;;
    \"*\") value=${value#\"}; value=${value%\"} ;;
  esac
  [ -n "$bearer" ] && { printf '{"Authorization": "Bearer %s"}\n' "$value"; exit; }
  export "$name=$value"
done < "$file"
[ -n "$bearer" ] && exit 1
exec "$@"
"""


def ground():
    return Path(os.environ.get("XDG_DATA_HOME") or HOME / ".local" / "share") / "touchstone"


def files_of(folder):
    """Each file of a skill by its path in it. What leads out of it does not belong to it."""
    folder, found, size = Path(folder).resolve(), {}, 0
    for top, folders, names in os.walk(folder):
        folders[:] = sorted(each for each in folders if each not in NOT_OURS)
        for name in sorted(names):
            path = Path(top) / name
            if name in NOT_OURS or not path.is_file() or folder not in path.resolve().parents:
                continue
            size += path.stat().st_size
            if len(found) >= FILES or size > BYTES:
                raise Refused(folder.name + " is too large for a skill")
            found[path.relative_to(folder).as_posix()] = path
    return found


def packed(folder):
    """A skill as it travels: by path the bytes of each file, and whether it is run."""
    return {
        name: [base64.b64encode(path.read_bytes()).decode(), os.access(path, os.X_OK)]
        for name, path in files_of(folder).items()
    }


def digest(pack):
    return hashlib.sha256(json.dumps(pack, sort_keys=True).encode()).hexdigest()[:16]


def unpacked(pack, folder):
    """Puts a skill where it belongs, all of it or nothing."""
    fresh, folder = Path(str(folder) + ".new"), Path(folder)
    shutil.rmtree(fresh, ignore_errors=True)
    for name, (content, is_run) in pack.items():
        path = fresh / name
        if Path(name).is_absolute() or ".." in Path(name).parts:
            raise Refused("a file of a skill stays in its folder")
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(base64.b64decode(content))
        path.chmod(0o755 if is_run else 0o644)
    if not (fresh / "SKILL.md").is_file():
        shutil.rmtree(fresh, ignore_errors=True)
        raise Refused("a skill has a SKILL.md")
    shutil.rmtree(folder, ignore_errors=True)
    fresh.rename(folder)


def shelves(homes):
    """Where the programs of this machine look for skills, each place once."""
    places = [claude_home(home) / "skills" for home in homes if claude_home(home).is_dir()]
    places += [HOME / ".agents" / "skills"] if (HOME / ".codex").is_dir() else []
    return list({place.resolve(): place for place in places}.values())


def aside(path, when):
    """Moves something of the owner away from where ours is to be."""
    name = path.relative_to(HOME).as_posix() if HOME in path.parents else path.name
    to = OURS.parent / "before" / when / name
    to.parent.mkdir(parents=True, exist_ok=True)
    to.parent.chmod(0o700)
    shutil.move(str(path), str(to))


def lay_skills(homes, skills, packs, replace, laid, when):
    store, told, missing = ground() / "skills", {}, []
    store.mkdir(parents=True, exist_ok=True)
    places = shelves(homes)
    for name, wanted in skills.items():
        mine, had = store / name, laid.get(name)
        now = digest(packed(mine)) if mine.is_dir() else None
        if now and had and now not in (had, wanted) and name not in replace:
            # Somebody went on writing here, which is not to be lost.
            told[name] = "changed"
            continue
        if now != wanted:
            if name not in packs:
                missing.append(name)
                continue
            if now and now != had:
                aside(mine, when)
            unpacked(packs[name], mine)
        laid[name], told[name] = wanted, "laid"
        for place in places:
            link = place / name
            if link.is_symlink() and link.resolve() == mine.resolve():
                continue
            if link.is_symlink() or link.exists():
                is_same = link.is_dir() and digest(packed(link)) == wanted
                if not is_same and name not in replace:
                    told[name] = "own"
                    continue
                aside(link, when)
            place.mkdir(parents=True, exist_ok=True)
            link.symlink_to(mine)
    for name in [each for each in laid if each not in skills]:
        for place in places:
            link = place / name
            if link.is_symlink() and link.resolve() == (store / name).resolve():
                link.unlink()
        if (store / name).is_dir():
            aside(store / name, when)
        del laid[name]
    return told, missing


def call(program, *words, home=""):
    """Lets a program change its own settings: why it did not, and what it said."""
    path = os.pathsep.join([os.environ.get("PATH", ""), *PATHS])
    found = shutil.which(program, path=path)
    if not found:
        return program + " is not installed here", ""
    around = dict(os.environ, PATH=path, **({"CLAUDE_CONFIG_DIR": home} if home else {}))
    try:
        done = subprocess.run(
            [found, *words], env=around, cwd=str(HOME), timeout=40,
            stdin=subprocess.DEVNULL, capture_output=True,
        )  # fmt: skip
    except (OSError, subprocess.TimeoutExpired):
        return program + " does not answer", ""
    said = done.stdout.decode(errors="replace")
    if not done.returncode:
        return "", said
    return (done.stderr.decode(errors="replace") or said).strip()[-300:] or "it was refused", ""


def put_address(name, it):
    """Codex itself would begin to sign in at once, in a browser that nobody asked for."""
    path = (HOME / ".codex" / "config.toml").resolve()
    before = path.read_bytes() if path.is_file() else None
    start = (before or b"").rstrip()
    table = "[mcp_servers." + name + "]\nurl = " + json.dumps(it["url"]) + "\n"
    fresh = path.with_name(path.name + ".new")
    fresh.write_bytes(start + (b"\n\n" if start else b"") + table.encode())
    fresh.chmod(path.stat().st_mode & 0o777 if before is not None else 0o600)
    fresh.replace(path)
    problem, _ = call("codex", "mcp", "get", name, "--json")
    if problem and before is not None:
        path.write_bytes(before)
    elif problem:
        path.unlink()
    return problem


def servers_of_codex():
    """By name what it has, in its own words: not every Python here can read its settings."""
    problem, said = call("codex", "mcp", "list", "--json")
    try:
        return (
            {}
            if problem
            else {each["name"]: each.get("transport") or {} for each in json.loads(said)}
        )
    except (ValueError, KeyError, TypeError):
        return {}


def copied(paths, when):
    """The settings of the programs as they were, before something in them is changed."""
    for path in paths:
        if path.is_file():
            to = OURS.parent / "before" / when / path.relative_to(HOME)
            to.parent.mkdir(parents=True, exist_ok=True)
            (OURS.parent / "before").chmod(0o700)
            shutil.copy2(str(path), str(to))
            to.chmod(0o600)


def for_disk(each):
    """A server as Claude Code keeps it, for sessions that nobody begins from Touchstone."""
    keys = str(ground() / "with-keys")
    if each["url"]:
        server = {"type": "http", "url": each["url"]}
        if each["bearer"]:
            server["headersHelper"] = shlex.quote(keys) + " --bearer " + each["bearer"]
        return server
    if not each["variables"]:
        return {"command": each["command"], "args": each["args"]}
    words = [",".join(each["variables"]), each["command"], *each["args"]]
    return {"command": keys, "args": words}


def ways(homes):
    """Each program that keeps servers: what it is called in the records, what it has, and how one
    is put there and taken away."""
    for home in homes:
        if not claude_home(home).is_dir():
            continue
        own = json_of((Path(home).expanduser() if home else HOME) / ".claude.json")
        yield (
            "claude " + home,
            own.get("mcpServers") or {},
            for_disk,
            lambda name, it, home=home: call(
                "claude", "mcp", "add-json", "-s", "user", name, json.dumps(it), home=home
            )[0],
            lambda name, home=home: call("claude", "mcp", "remove", "-s", "user", name, home=home)[
                0
            ],
        )
    if (HOME / ".codex").is_dir():

        def put(name, it):
            if "url" in it:
                return put_address(name, it)
            return call("codex", "mcp", "add", name, "--", it["command"], *it["args"])[0]

        yield (
            "codex",
            servers_of_codex(),
            # It takes a token only from what is around it, which a terminal has not.
            lambda each: None if each["bearer"] else for_disk(each),
            put,
            lambda name: call("codex", "mcp", "remove", name)[0],
        )


def lay_servers(homes, servers, replace, laid, connected, when):
    told, there, is_copied = [], variables(), False

    def change(what, *given):
        nonlocal is_copied
        if not is_copied:
            places = [Path(home).expanduser() if home else HOME for home in homes]
            settings = [
                place / ".claude.json" for place in places if HOME in (place, *place.parents)
            ]
            copied([*settings, HOME / ".codex" / "config.toml"], when)
            is_copied = True
        return what(*given)

    for who, has, shaped, put, remove in ways(homes):
        ours = laid.setdefault(who, {})
        for each in servers:
            name, it = each["name"], shaped(each)

            def say(state, problem="", name=name, who=who):
                told.append({"name": name, "provider": who.split()[0], "state": state})
                if problem:
                    told[-1]["problem"] = problem

            mark = json.dumps(it, sort_keys=True)
            if who.startswith("claude") and each["url"] and each["url"] in connected:
                # The account brings it along already, with its login.
                it = None
            if it is None:
                say("apart")
            elif not all(there.get(key) for key in wants(each)):
                say("missing")
            elif name in has and name not in ours and name not in replace:
                is_same = bool(each["url"]) and has[name].get("url") == each["url"]
                say("laid" if is_same else "own")
            elif name in has and ours.get(name) == mark:
                say("laid")
                continue
            else:
                problem = change(remove, name) if name in has else ""
                problem = problem or change(put, name, it)
                say("failed" if problem else "laid", problem)
                if not problem:
                    ours[name] = mark
                continue
            if name in ours and it is None:
                change(remove, name)
                del ours[name]
        for name in [each for each in ours if each not in {one["name"] for one in servers}]:
            if name not in has or not change(remove, name):
                del ours[name]
    return told


def lay(homes, skills, servers, mark, packs=None, replace=(), connected=(), **_):
    """All that Touchstone keeps, as it is to be here. Skills whose files are needed are named."""
    OURS.parent.mkdir(parents=True, exist_ok=True)
    when, kept = time.strftime("%Y-%m-%d %H%M%S"), OURS.parent / "laid.json"
    with open(OURS.parent / "laid.lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        laid = json_of(kept)
        before = json.dumps(laid, sort_keys=True)
        had, mine = laid.setdefault("skills", {}), laid.setdefault("servers", {})
        told, missing = lay_skills(homes, skills, packs or {}, replace, had, when)
        said = []
        if not missing:
            if servers:
                keys = ground() / "with-keys"
                keys.write_text(WITH_KEYS)
                keys.chmod(0o755)
            said = lay_servers(homes, servers, replace, mine, connected, when)
            laid["mark"] = mark
            laid["told"] = {"skills": told, "servers": said}
        if json.dumps(laid, sort_keys=True) != before:
            fresh = kept.with_suffix(".new")
            fresh.write_text(json.dumps(laid))
            fresh.replace(kept)
    return {"missing": missing, "skills": told, "servers": said}


def pack(homes, names, **_):
    """Skills of this machine, for Touchstone to keep."""
    places = [*(claude_home(home) / "skills" for home in homes)]
    places += [HOME / ".agents" / "skills", HOME / ".codex" / "skills"]
    found = {}
    for name in names:
        here = next((p / name for p in places if (p / name / "SKILL.md").is_file()), None)
        if here is None:
            raise Refused(name + " is not here any more")
        found[name] = packed(here)
    return {"packs": found}


DEEDS.update(lay=lay, pack=pack)
