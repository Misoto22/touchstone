"""Keeps one session of Claude Code open, and is there for whoever talks to it.

Like `there.py` it lies on each machine as it is, so it needs nothing but the standard library
of Python 3.9. A program that stays open answers at once, hears what is said while it works, and
can ask its owner something. It ends by itself when nobody has said anything for a while.

    python3 host.py claude ID    with what to run on standard input, as JSON

It listens at the socket ID.sock beside ID.json, where it says how the session is:

    {"do": "say", "text": …, "is_mail": …}      goes to the agent, also while it works
    {"do": "answer", "ask": …, "allow": …}      to what it asked
    {"do": "interrupt"}                         stops what it does, and stays open
    {"do": "end"}                               closes it
    {"do": "flow"}                              tells what it writes, while it writes it
"""

import contextlib
import json
import os
import signal
import socket
import subprocess
import sys
import threading
import time
import uuid
from pathlib import Path

#: Seconds without a word after which it ends, and while something goes on behind.
QUIET, QUIET_BEHIND = 900, 6 * 3600
#: The same where nothing was said yet: it was started only to be quick.
QUIET_FRESH = 180
#: Seconds that the program may take to close by itself, and characters of an input that are shown.
CLOSING, SHOWN = 10, 20_000
#: What writes files, and letters of what it would write that are kept to be compared.
WRITES, KEPT = ("Edit", "Write", "MultiEdit", "NotebookEdit"), 400_000
#: Seconds in which what is written is gathered, and after which a reader is told that it goes on.
GATHER, BEAT = 0.03, 15
#: What the owner is asked about that is no permission.
QUESTION, PLAN = "AskUserQuestion", "ExitPlanMode"
#: Letters of the name of a command, and of what it is for.
NAME, ABOUT = 80, 160
#: What the words of the app for it are to the program.
WAYS = {"plan": "plan", "edits": "acceptEdits", "auto": "auto"}


def commands(told):
    """What can be written after a `/`, as the program says when it begins."""
    found = []
    for each in told.get("commands") or ():
        about = str(each.get("menuDescription") or each.get("description") or "")
        about = about.removesuffix(str(each.get("descriptionEnding") or ""))
        found.append(
            {
                "name": str(each.get("name") or "")[:NAME],
                "about": " ".join(about.split())[:ABOUT],
                "hint": str(each.get("argumentHint") or "")[:NAME],
                # Another folder does not have it.
                "is_of_folder": each.get("source") == "project",
            }
        )
    return [each for each in found if each["name"]]


def asked(request_id, request):
    """A question as the owner sees it."""
    tool, given = request.get("tool_name") or "", request.get("input") or {}
    told = {"id": request_id, "at": time.time(), "tool": tool, "kind": "permission", "text": ""}
    if tool == QUESTION:
        told["kind"], told["questions"] = (
            "question",
            [
                {
                    "question": str(each.get("question") or ""),
                    "header": str(each.get("header") or ""),
                    "is_multiple": bool(each.get("multiSelect")),
                    "options": [
                        {
                            "label": str(o.get("label") or ""),
                            "about": str(o.get("description") or ""),
                        }
                        for o in each.get("options") or ()
                    ],
                }
                for each in given.get("questions") or ()
            ],
        )
    elif tool == PLAN:
        told["kind"], told["text"] = "plan", str(given.get("plan") or "")[:SHOWN]
    else:
        for key in ("command", "file_path", "notebook_path", "url", "pattern", "query"):
            if given.get(key):
                told["text"] = str(given[key])[:SHOWN]
                break
        else:
            told["text"] = json.dumps(given, ensure_ascii=False)[:SHOWN] if given else ""
    if tool in WRITES and len(json.dumps(given)) <= KEPT:
        told["given"] = given
    told["about"] = str(request.get("description") or "")[:500]
    told["can_remember"] = bool(remembered(request))
    return told


def remembered(request):
    """The rules that would let it do this again. They hold for this session, and no longer."""
    return [
        dict(each, destination="session")
        for each in request.get("permission_suggestions") or ()
        if each.get("type") == "addRules" and each.get("behavior") == "allow"
    ]


def answered(request, answer):
    """What the program is told about its question."""
    given = request.get("input") or {}
    if not answer.get("allow"):
        words = str(answer.get("words") or "").strip()
        return {"behavior": "deny", "message": words or "The owner said no. Do not try it again."}
    if request.get("tool_name") == QUESTION:
        given = dict(given, answers=answer.get("answers") or {})
    told = {"behavior": "allow", "updatedInput": given}
    if answer.get("remember"):
        told["updatedPermissions"] = remembered(request)
    return told


def surrounded(spec):
    """Its environment: that of this machine, without what it must not know."""
    without = tuple(spec.get("without", ()))
    plain = {name: value for name, value in os.environ.items() if not name.startswith(without)}
    return dict(plain, **spec["env"])


class Host:
    def __init__(self, folder, id_, spec):
        self.state, self.place = folder / (id_ + ".json"), folder / (id_ + ".sock")
        self.kept = dict(spec["kept"], pid=os.getpid(), is_fresh=not spec["text"])
        self.lock, self.asks, self.behind = threading.RLock(), {}, set()
        #: Where the commands of the program are kept, and the question that they answer.
        self.known, self.first = Path(spec["known"]), ""
        self.working, self.ending, self.heard = 0, False, time.monotonic()
        #: Tools that its owner allowed for all sessions.
        self.freely = spec["freely"]
        #: When it last had nothing to do. A record that is newer was written by somebody else.
        self.rested = 0.0
        #: What it writes now: which one it is, its text, and whether that is all of it.
        self.saying, self.news = (0, "", True), threading.Condition()
        log = folder / (id_ + ".log")
        self.log = open(log, "wb", buffering=0)  # noqa: SIM115
        log.chmod(0o600)
        self.program = subprocess.Popen(
            spec["command"], cwd=spec["folder"], env=surrounded(spec),
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=self.log,
        )  # fmt: skip

    def tell(self):
        """Write down how it is, whole or not at all."""
        with self.lock:
            told = dict(
                self.kept,
                is_working=self.working > 0,
                is_behind=bool(self.behind),
                rested=self.rested,
                asks=[asked(id_, request) for id_, request in self.asks.items()],
            )
            new = self.state.with_suffix(".new")
            new.touch(mode=0o600)
            new.write_text(json.dumps(told))
            new.replace(self.state)

    def put(self, told):
        with self.lock:
            self.program.stdin.write(json.dumps(told).encode() + b"\n")
            self.program.stdin.flush()

    def turn(self, way):
        """What it may do by itself from now on."""
        self.kept["way"] = way
        self.control(subtype="set_permission_mode", mode=WAYS[way])

    def say(self, text, way, is_mail=False):
        """Without a way, it works on as freely as it did."""
        with self.lock:
            if way and way != self.kept["way"]:
                self.turn(way)
            self.working, self.heard = self.working + 1, time.monotonic()
            self.kept["is_fresh"] = False
            self.tell()
            # Claude Code must not take what another agent wrote for the words of the owner.
            marks = {"isSynthetic": True} if is_mail else {}
            self.put({"type": "user", "message": {"role": "user", "content": text},
                      "parent_tool_use_id": None, "session_id": "", **marks})  # fmt: skip

    def control(self, **request):
        id_ = str(uuid.uuid4())
        self.put({"type": "control_request", "request_id": id_, "request": request})
        return id_

    def respond(self, id_, **response):
        self.put({"type": "control_response", "response": dict(response, request_id=id_)})

    def begin(self):
        self.first = self.control(subtype="initialize")

    def learn(self, response):
        """Keep what the program can be told to do, for when nobody is here to ask."""
        told = commands(response.get("response") or {})
        if response.get("request_id") != self.first or not told:
            return
        new = self.known.with_suffix("." + str(os.getpid()))
        new.touch(mode=0o600)
        kept = {name: self.kept[name] for name in ("folder", "home", "project")}
        new.write_text(json.dumps(dict(kept, commands=told)))
        new.replace(self.known)

    def meet(self, servers):
        """Keep how its MCP servers stand, which it says when it takes up something."""
        try:
            kept = json.loads(self.known.read_text())
        except (OSError, ValueError):
            return
        about = [{key: str(each.get(key) or "") for key in ("name", "status")} for each in servers]
        if about == kept.get("servers"):
            return
        new = self.known.with_suffix("." + str(os.getpid()))
        new.touch(mode=0o600)
        new.write_text(json.dumps(dict(kept, servers=about)))
        new.replace(self.known)

    def hear(self):
        """Take in what the program says until it ends."""
        for line in self.program.stdout:
            self.heard = time.monotonic()
            try:
                told = json.loads(line)
            except ValueError:
                self.log.write(line)
                continue
            kind = told.get("type")
            if kind == "control_request":
                self.ask(told["request_id"], told.get("request") or {})
            elif kind == "control_cancel_request":
                with self.lock:
                    self.asks.pop(told.get("request_id"), None)
                    self.tell()
            elif kind == "stream_event":
                # Another agent that it asked writes for it, not for the owner.
                if not told.get("parent_tool_use_id"):
                    self.write(told.get("event") or {})
            elif kind == "control_response":
                self.learn(told.get("response") or {})
            else:
                self.log.write(line)
                self.follow(kind, told)
                if kind == "system" and told.get("subtype") == "init":
                    self.meet(told.get("mcp_servers") or ())
        self.ending = True

    def write(self, event):
        """Take in a piece of what it writes."""
        which, text, is_whole = self.saying
        kind, block = event.get("type"), event.get("content_block") or {}
        if kind == "content_block_start" and block.get("type") == "text":
            saying = (which + 1, block.get("text") or "", False)
        elif kind == "content_block_delta" and "text" in event["delta"] and not is_whole:
            saying = (which, text + event["delta"]["text"], False)
        elif kind in ("content_block_stop", "message_stop") and not is_whole:
            saying = (which, text, True)
        else:
            return
        with self.news:
            self.saying = saying
            self.news.notify_all()

    def flow(self, line):
        """Tell a reader what it writes: first all that is there, then what is added."""
        known, length = (self.saying[0], True), len(self.saying[1])
        if not self.saying[2]:
            known, length = (0, True), 0
        while not self.ending:
            with self.news:
                if (self.saying[0], self.saying[2], len(self.saying[1])) == (*known, length):
                    self.news.wait(BEAT)
                which, text, is_whole = self.saying
            if which != known[0]:
                length = 0
            elif len(text) == length and is_whole == known[1]:
                line.sendall(b"\n")
                continue
            told = {"id": which, "from": length, "text": text[length:], "is_whole": is_whole}
            line.sendall(json.dumps(told).encode() + b"\n")
            known, length = (which, is_whole), len(text)
            time.sleep(GATHER)

    def follow(self, kind, told):
        word = told.get("subtype")
        if kind == "result":
            with self.lock:
                # What was said while it worked may have been taken up in the same turn.
                self.working, self.rested = 0, time.time()
                self.asks.clear()
                self.tell()
        elif kind == "assistant" and not self.working:
            # It goes on by itself, such as when something behind has ended.
            with self.lock:
                self.working = 1
                self.tell()
        elif word == "task_started":
            self.behind.add(told.get("task_id"))
            self.tell()
        elif word == "task_notification":
            self.behind.discard(told.get("task_id"))
            self.tell()

    def ask(self, id_, request):
        if request.get("subtype") != "can_use_tool":
            self.respond(id_, subtype="error", error="nobody here can answer that")
            return
        if request.get("tool_name") in self.freely:
            self.respond(id_, subtype="success", response=answered(request, {"allow": True}))
            return
        with self.lock:
            self.asks[id_] = request
            self.tell()

    def answer(self, told):
        with self.lock:
            request = self.asks.pop(told.get("ask"), None)
            if request is None:
                return "that was answered already"
            self.respond(told["ask"], subtype="success", response=answered(request, told))
            if told.get("allow") and request.get("tool_name") == PLAN:
                # A plan that was agreed to is carried out, not asked about file by file.
                self.turn("edits")
            self.heard = time.monotonic()
            self.tell()
        return ""

    def obey(self, told):
        """Do what was asked for. Gives why it was not done, or nothing."""
        if self.ending:
            return "it has ended"
        if told["do"] == "say":
            self.say(told["text"], told["way"], told.get("is_mail", False))
        elif told["do"] == "answer":
            return self.answer(told)
        elif told["do"] == "interrupt":
            with self.lock:
                for id_ in list(self.asks):
                    self.answer({"ask": id_, "allow": False, "words": "The owner stopped this."})
            self.control(subtype="interrupt")
        elif told["do"] == "end":
            self.ending = True
        return ""

    def is_done(self):
        quiet = time.monotonic() - self.heard
        busy = self.working or self.asks
        fresh = QUIET_FRESH if self.kept["is_fresh"] else QUIET
        return not busy and quiet > (QUIET_BEHIND if self.behind else fresh)

    def listen(self):
        # A path to a socket may not be long, so it is named from where it lies.
        os.chdir(self.place.parent)
        with contextlib.suppress(FileNotFoundError):
            os.unlink(self.place.name)
        with socket.socket(socket.AF_UNIX) as door:
            door.bind(self.place.name)
            os.chmod(self.place.name, 0o600)
            door.listen()
            door.settimeout(0.5)
            print("ready", flush=True)
            sys.stdout.close()
            while not self.ending and not self.is_done():
                try:
                    line, _ = door.accept()
                except OSError:
                    continue
                threading.Thread(target=self.serve, args=(line,), daemon=True).start()
            self.ending = True
            os.unlink(self.place.name)

    def serve(self, line):
        with line, contextlib.suppress(OSError, ValueError, KeyError):
            line.settimeout(10)
            with line.makefile("rb") as words:
                told = json.loads(words.readline())
            if told["do"] == "flow":
                self.flow(line)
            else:
                line.sendall(json.dumps({"problem": self.obey(told)}).encode() + b"\n")

    def close(self):
        with contextlib.suppress(OSError):
            self.program.stdin.close()
        try:
            self.program.wait(CLOSING)
        except subprocess.TimeoutExpired:
            self.program.send_signal(signal.SIGINT)
            with contextlib.suppress(subprocess.TimeoutExpired):
                self.program.wait(CLOSING)
            self.program.kill()
        with self.lock:
            self.working = 0
            self.asks.clear()
            self.tell()


def main():
    spec = json.loads(sys.stdin.read())
    host = Host(Path(__file__).resolve().parent, sys.argv[2], spec)
    host.begin()
    if spec["text"]:
        host.say(spec["text"], spec["kept"]["way"], spec["is_mail"])
    else:
        host.rested = time.time()
        host.tell()
    threading.Thread(target=host.hear, daemon=True).start()
    host.listen()
    host.close()


if __name__ == "__main__":
    main()
