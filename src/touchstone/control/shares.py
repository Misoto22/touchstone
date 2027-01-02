"""Runs on a machine, by itself: says what the machine is used for, and by whom.

The standard library alone, and no newer than Python 3.9, for it is sent over SSH as it is.
It changes nothing. Of the words that a process was started with it tells none.
"""

import collections
import json
import os
import re
import subprocess
import sys
import time
from pathlib import Path

#: So many are told, those that take the most first.
MOST = 14
#: What a program is known by, in what it was started as. The first that fits counts.
KNOWN = (
    (r"ComfyUI", "pictures", "ComfyUI"),
    (r"(^|/)(ollama|llama-server|mlx_lm|lms|LM Studio)|splash", "models", "Local models"),
    (r"CoreSimulator|/Simulator\.app/", "simulators", "Simulators"),
    (r"xcodebuild|XCBBuildService|SWBBuildService|swift-frontend|/Xcode\.app/", "build", "Xcode"),
    (r"com\.apple\.Virtualization|qemu-system|colima|limactl", "containers", "Virtual machine"),
    (r"(^|/)postgres(:| |$)", "database", "Postgres"),
    (r"buildkitd", "build", "Docker build"),
    (r"(^|/)(k3s|containerd|dockerd|docker-proxy|runc)", "containers", "Containers"),
    (r"Runner\.(Listener|Worker)", "ci", "CI runner"),
    (r"Google Chrome|Safari|Firefox", "browser", "Browser"),
)


def run(*words):
    try:
        return subprocess.run(words, capture_output=True, text=True, timeout=15).stdout
    except (OSError, subprocess.SubprocessError):
        return ""


def processes():
    """By number: parent, share of a core, bytes, and how it was started."""
    found = {}
    for line in run("ps", "-Aww", "-o", "pid=,ppid=,pcpu=,rss=,args=").splitlines():
        parts = line.split(None, 4)
        if len(parts) == 5:
            pid, parent, used, memory, words = parts
            found[int(pid)] = [int(parent), float(used) / 100, int(memory) * 1024, words]
    return found


def ticks():
    """What each process has had of the processor since it began, in seconds. Linux only."""
    found, rate = {}, os.sysconf("SC_CLK_TCK")
    for path in Path("/proc").glob("[0-9]*/stat"):
        try:
            parts = path.read_text().rpartition(")")[2].split()
            found[int(path.parent.name)] = (int(parts[11]) + int(parts[12])) / rate
        except (OSError, ValueError, IndexError):
            continue
    return found


def footprints():
    """What each process really takes on a Mac, where `ps` counts shared memory many times."""
    found, units = {}, {"B": 1, "K": 1024, "M": 1048576, "G": 1073741824}
    for line in run("top", "-l", "1", "-stats", "pid,mem").splitlines():
        told = re.match(r"\s*(\d+)\*?\s+(\d+)([BKMG])", line)
        if told:
            found[int(told[1])] = int(told[2]) * units[told[3]]
    return found


#: What a model is for, by the words in its name. The first that fits counts.
USES = (
    (r"wan2|i2v|t2v|video|ltx|mochi", "video"),
    (r"krea|flux|qwen-image|z-image|zimage|diffusion|sdxl|ideogram|image", "image"),
    (r"asr|whisper|tts|speech|audio", "speech"),
    (r"embed|rerank|bge-", "search"),
)


def models():
    """Models that lie on its disk, from Hugging Face and Ollama."""
    found = []
    for folder in (Path.home() / ".cache/huggingface/hub").glob("models--*"):
        try:
            size = sum(each.stat().st_size for each in (folder / "blobs").glob("*"))
        except OSError:
            continue
        # What is smaller is a leaflet about a model and no model.
        if size > 2e8:
            found.append({"name": folder.name[8:].replace("--", "/"), "size": size})
    for path in (Path.home() / ".ollama/models/manifests").glob("*/library/*/*"):
        try:
            layers = json.loads(path.read_text())["layers"]
            size = sum(each["size"] for each in layers)
        except (OSError, ValueError, KeyError, TypeError):
            continue
        found.append({"name": f"{path.parent.name}:{path.name}", "size": size})
    for each in found:
        name = each["name"].lower()
        each["use"] = next((use for form, use in USES if re.search(form, name)), "text")
    return sorted(found, key=lambda each: -each["size"])


def folders(pids):
    """Where processes work, as far as this account may know it."""
    if sys.platform != "darwin":
        found = {}
        for pid in pids:
            try:
                found[pid] = os.readlink(f"/proc/{pid}/cwd")
            except OSError:
                continue
        return found
    found, pid = {}, 0
    for line in run("lsof", "-a", "-d", "cwd", "-Fn", "-p", ",".join(map(str, pids))).splitlines():
        if line[:1] == "p":
            pid = int(line[1:])
        elif line[:1] == "n":
            found[pid] = line[1:]
    return found


def sessions():
    """Which process is which session of Claude Code, as it keeps it itself."""
    found = {}
    for home in Path.home().glob(".claude*"):
        for path in (home / "sessions").glob("*.json"):
            try:
                told = json.loads(path.read_text())
                found[int(told["pid"])] = (str(told["sessionId"]), str(told.get("cwd") or ""))
            except (OSError, ValueError, KeyError, TypeError):
                continue
    return found


def graphics():
    """Bytes that each process holds on the graphics card."""
    found = {}
    asked = "--query-compute-apps=pid,used_memory"
    for line in run("nvidia-smi", asked, "--format=csv,noheader,nounits").splitlines():
        pid, _, memory = line.partition(",")
        if pid.strip().isdigit() and memory.strip().isdigit():
            found[int(pid)] = int(memory) * 1048576
    return found


def project(folder):
    """The repository of a folder, also of one of its worktrees."""
    at = Path(folder)
    for each in (at, *at.parents):
        mark = each / ".git"
        try:
            if mark.is_dir():
                return each.name
            if mark.is_file():
                told = re.match(r"gitdir: (.+)/\.git/worktrees/", mark.read_text(errors="replace"))
                return Path(told[1]).name if told else each.name
        except OSError:
            return ""
    return ""


def told(all_, known, places, cards):
    """What goes together: a session or a job with all that it started, and the rest by kind."""
    sums = collections.defaultdict(lambda: [0.0, 0, 0])
    below = collections.defaultdict(list)
    for pid, (parent, *_) in all_.items():
        below[parent].append(pid)
    jobs = {}
    for pid, (_, _, _, words) in all_.items():
        if "Runner.Worker" in words:
            # What a job works at stands in the words of what it started.
            names, waiting = [], [pid]
            while waiting:
                at = waiting.pop()
                waiting += below[at]
                names += re.findall(r"/_work/([\w.-]+)/", places.get(at, "") + " " + all_[at][3])
            names = [each for each in names if not each.startswith("_")]
            jobs[pid] = names[0] if names else ""
    for pid, (_, used, memory, words) in all_.items():
        kind, name, at, seen = "", "", pid, set()
        while at in all_ and at not in seen:
            seen.add(at)
            if at in known:
                session, folder = known[at]
                kind, name = "session", f"{project(folder) or Path(folder).name}|{session}"
                break
            if at in jobs:
                kind, name = "ci", f"{jobs[at]}|" if jobs[at] else "CI runner"
                break
            at = all_[at][0]
        if not kind:
            for form, each, title in KNOWN:
                if re.search(form, words.split(" --")[0]):
                    kind, name = each, title
                    break
        if not kind:
            own = project(places.get(pid, "")) if pid in places else ""
            kind, name = ("project", own + "|") if own else ("other", "")
        total = sums[kind, name]
        total[0] += used
        total[1] += memory
        total[2] += cards.get(pid, 0)
    shares = []
    for (kind, name), (used, memory, card) in sums.items():
        first, mark, session = name.partition("|")
        shares.append(
            {
                "kind": kind,
                "name": "" if mark else first,
                "project": first if mark else "",
                "session": session,
                "used": round(used, 3),
                "memory": memory,
                "graphics": card,
            }
        )
    whole = float(sum(each["memory"] for each in shares)) or 1.0
    shares.sort(key=lambda each: -(each["used"] + each["memory"] / whole + each["graphics"] / 1e9))
    small = [each for each in shares if each["used"] >= 0.01 or each["memory"] > 2e8]
    return [each for each in small if each["kind"] != "other"][:MOST] + [
        each for each in shares if each["kind"] == "other"
    ]


def main():
    all_ = processes()
    if sys.platform == "darwin":
        for pid, memory in footprints().items():
            if pid in all_:
                all_[pid][2] = memory
    else:
        # `ps` tells there what a process took since it began, which says nothing of now.
        before, began = ticks(), time.monotonic()
        time.sleep(1)
        after, took = ticks(), time.monotonic() - began
        for pid, each in all_.items():
            each[1] = max(0.0, after.get(pid, 0) - before.get(pid, after.get(pid, 0))) / took
    busy = [pid for pid, each in all_.items() if each[1] >= 0.01 or each[2] > 5e7]
    workers = [pid for pid, each in all_.items() if "_work/" in each[3]]
    places = folders(sorted({*busy, *workers})[:400])
    shares = told(all_, sessions(), places, graphics())
    print(json.dumps({"shares": shares, "models": models()}))


if __name__ == "__main__":
    main()
