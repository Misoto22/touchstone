"""Claude Code and Codex on every machine: what was said there, and going on with it."""

import base64
import datetime as dt
import json
import re
import threading
import time
from collections.abc import Callable, Mapping
from concurrent.futures import ThreadPoolExecutor
from importlib.resources import files
from pathlib import Path
from typing import Annotated, Any, Literal

from pydantic import Field, StringConstraints, model_validator

from touchstone import choices, conventions, kit
from touchstone.command import environment, run
from touchstone.config import ConfigError, Effort
from touchstone.control.archive import Archive, is_away
from touchstone.control.completing import Completing
from touchstone.control.labels import Labels, labelled
from touchstone.control.local import Server
from touchstone.control.naming import Names
from touchstone.control.sent import Sent
from touchstone.control.settings import Machine
from touchstone.conventions import Work
from touchstone.records import Record

#: Seconds a list of sessions counts, and what is known of a machine, and a list for somebody who
#: needs it as it is now.
_LISTED, _KNOWN, _JUST = 8, 300, 2
_PATIENCE = 45
#: Seconds that one question may wait for something new to be said. Less than the patience.
_WAITED = 25
#: How the program that knows about sessions is run on a machine.
_THERE = 'PATH="/opt/homebrew/bin:/usr/local/bin:$PATH" python3 -'
#: Seconds in which a machine waits for what its sessions write, and how much later it may say so.
_GATHERED, _LATE = 100, 20
#: To begin may mean to bring a whole repository there first.
_LONG_PATIENCE = 660
#: What takes longer than an answer: a repository is brought, or a folder with all its packages is
#: looked through or removed.
_LONG = ("lay", "pack", "begin", "keep", "trees", "sizes", "put_away", "check")
_PATIENCES = dict.fromkeys(_LONG, _LONG_PATIENCE) | {"collect": _GATHERED + _LATE}

#: Between `there.py` and a part that is sent after it, so that this can import from it.
_JOINED = "\n\nsys.modules['touchstone.control.there'] = sys.modules[__name__]\n\n"

#: The types of pictures that are passed on.
_PICTURES = ("image/png", "image/jpeg", "image/gif", "image/webp")
#: How much of a session the one that takes it over is told, in letters.
_HANDED = 12_000
#: What a session is told that only answers beside another one. Programs leave such words out of
#: what they show.
_ASIDE = (
    "<system-reminder>The owner asks this beside the session, in a copy of it. Answer it in words, "
    "and change nothing. Do not go on with the work of the session and make no plan for it."
    "</system-reminder>"
)
#: What a name is found by: so many of the last things its owner wrote, and letters of each.
_HEARD, _EACH = 12, 400
#: A command of the program, which it takes only when it rests. A path has more of these strokes.
_COMMAND = re.compile(r"/[\w:.-]+(\s|$)")


class Talk(Record):
    """A session on the same machine."""

    provider: Literal["claude", "codex"]
    id: Annotated[str, StringConstraints(pattern=r"^[\w-]+$", max_length=80)]


class Verdict(Record):
    """What its owner says to what a session asked."""

    ask: Annotated[str, StringConstraints(min_length=1, max_length=100)]
    allow: bool
    #: By question: the option that was chosen, several with a comma between, or other words.
    answers: dict[str, Annotated[str, StringConstraints(max_length=4_000)]] = Field(
        default_factory=dict
    )
    #: Why not, or what to do instead.
    words: Annotated[str, StringConstraints(max_length=4_000)] = ""
    #: It need not ask for this again, as long as it is open.
    remember: bool = False


class Begin(Record):
    """What the app sends: a new session, or something more to say in one."""

    text: Annotated[str, StringConstraints(max_length=120_000)] = ""
    #: What was sent along before, by the words that were given for it.
    files: Annotated[tuple[str, ...], Field(max_length=10)] = ()
    #: How freely it works: it only plans, it edits files, or it judges itself what is safe.
    mode: Literal["plan", "edits", "auto"] = "edits"
    name: Annotated[str, StringConstraints(pattern=r"^[\w.:-]*$", max_length=80)] = ""
    effort: Effort = ""
    #: For a new one: a model of a server on that machine itself, which Claude Code then works with.
    local: Annotated[str, StringConstraints(max_length=200)] = ""
    #: Whether it may use the Chrome of that machine, with the logins that are in it.
    chrome: bool = False
    #: MCP servers and skills that are on or off in this session alone. Nothing: as it was.
    switches: kit.Switches | None = None
    #: Only for a new one.
    #: Empty, like the model and the effort: what is usual on that machine.
    provider: Literal["", "claude", "codex"] = ""
    #: The repository to work in, as `owner/name`. Where its checkout lies is up to the rules, and
    #: a machine that has none gets one.
    repository: Annotated[str, StringConstraints(pattern=r"^([\w.-]+/[\w.-]+)?$")] = ""
    #: Or a folder that was listed.
    folder: Annotated[str, StringConstraints(max_length=500)] = ""
    #: In a worktree of its own with a new branch, beside the work that is in the folder.
    apart: bool = False
    #: What the branch is for. Without a topic it is called after the time.
    work: Work | None = None
    #: For a new one: the session that it takes over, mostly from another provider. It works in
    #: the same folder, and is told what was said there last.
    after: Talk | None = None
    #: Go on in a copy, and leave the session as it is.
    copied: Annotated[bool, Field(alias="copy")] = False
    #: Nothing is said yet. The program is started, so that it answers at once when something is.
    ready: bool = False
    #: Only answers, and stays out of the lists until its owner keeps it.
    aside: bool = False
    #: For a copy: what the owner asked last is asked again, as if nobody had answered it.
    again: bool = False
    #: Only when what it does now is done, and not into the middle of it.
    later: bool = False

    @property
    def waits(self) -> bool:
        """Whether it is for the next turn."""
        return self.later or bool(_COMMAND.match(self.text))

    @model_validator(mode="after")
    def _says_something(self) -> Begin:
        if not (self.text or self.files or self.ready or self.again):
            raise ValueError("nothing is said")
        if self.again and not self.copied:
            raise ValueError("only a copy is asked again")
        if self.local and self.provider not in ("", "claude"):
            raise ValueError("only Claude Code works with a local model")
        return self


class Busy(ConfigError):
    """It works now. Later it will listen."""


class Silent(ConfigError):
    """Nothing came back, so nobody knows what happened there."""


class _Kept:
    def __init__(self) -> None:
        self.told: dict[str, Any] = {}
        self.problem = ""
        self.asked = float("-inf")
        self.is_asking = False


class Sessions:
    def __init__(
        self,
        machines: Mapping[str, Machine],
        shells: Mapping[str, Callable[[str], list[str]]],
        sent: Sent,
        server_of: Callable[[str, str], Server],
    ) -> None:
        self._machines, self._shells, self._sent = machines, shells, sent
        self._server_of = server_of
        self.archive, self.labels = Archive(), Labels()
        #: The project of a repository, and whether that is its only one. Set by who knows.
        self.project_of: Callable[[str], tuple[str, bool]] = lambda name: (
            name.rpartition("/")[2],
            True,
        )
        #: What is known of the pull requests of all branches, by repository in small letters and
        #: branch. Set by who knows.
        self.pulls: Callable[[], Mapping[tuple[str, str], Record]] = dict
        # The project is known only later.
        self.names = Names(lambda folder: conventions.of(self.project_of(folder)[0]))
        self._script = files(__package__).joinpath("there.py").read_text(encoding="utf-8")
        self._guard = files(__package__).joinpath("guard.py").read_text(encoding="utf-8")
        self._host = files(__package__).joinpath("host.py").read_text(encoding="utf-8")
        self._kit_script = files(__package__).joinpath("there_kit.py").read_text(encoding="utf-8")
        self._lay_script = files(__package__).joinpath("there_lay.py").read_text(encoding="utf-8")
        self._talk = files(__package__).joinpath("talk.py").read_text(encoding="utf-8")
        #: Set by who carries mail between sessions. With what one shows who it is when it writes,
        #: where empty means that it cannot; that it has this now; that one works on a machine; and
        #: what is known of the mail among its items.
        self.key_of: Callable[[str, str, str], str] = lambda *_: ""
        self.keyed: Callable[[str, str, str, str], None] = lambda *_: None
        self.at_work: Callable[[str], None] = lambda _: None
        self.mail_in: Callable[[dict[str, Any], list[dict[str, Any]]], list[dict[str, Any]]] = (
            lambda _, items: items
        )
        self._kept = {
            (id_, deed): _Kept() for id_ in machines for deed in ("list", "around", "kit")
        }
        self._looks_again: set[str] = set()
        self._lock = threading.Lock()
        self._pool = ThreadPoolExecutor(max_workers=2 * max(1, len(machines)))
        self.completing = Completing(self.ask, self._pool)

    def remember(self) -> Any:
        return [[*key, kept.told] for key, kept in self._kept.items() if kept.told]

    def restore(self, told: Any) -> None:
        for id_, deed, said in told:
            if (id_, deed) in self._kept:
                self._kept[id_, deed].told = said

    def told(self) -> dict[str, Any]:
        """All sessions as they were known last, the latest first. What is old is asked again."""
        found, environments = [], []
        for id_, machine in self._machines.items():
            around, listed = self._known(id_, "around", _KNOWN), self._known(id_, "list", _LISTED)
            found += [each | {"machine": id_} for each in listed.told.get("sessions", ())]
            environments.append(
                {
                    "machine": id_,
                    "name": machine.name,
                    "is_here": not machine.host,
                    "problem": listed.problem or around.problem,
                    "is_known": bool(around.told and listed.told),
                    "programs": around.told.get("programs", []),
                    "folders": around.told.get("folders", []),
                    "usual": choices.usual(id_).model_dump(),
                    "root": around.told.get("root", ""),
                }
            )
        found.sort(key=lambda each: (not each["is_running"], -each["updated"]))
        marks, labels, pulls = self.archive.marks(), self.labels.all(), self.pulls()
        stows = {name: self._stows(name) for name in {each["project"] for each in found}}
        sessions = [
            _shown(each)
            | {
                "pull": (pull := _told_of(pulls, each)),
                "is_archived": is_away(
                    marks, each, is_merged=stows[each["project"]] and _is_merged(pull)
                ),
            }
            | labelled(labels, each)
            for each in found
        ]
        names = self.names.named(sessions)
        sessions = [each | name for each, name in zip(sessions, names, strict=True)]
        return {"environments": environments, "sessions": sessions}

    def _stows(self, folder: str) -> bool:
        return conventions.of(self.project_of(folder)[0]).stowed

    def work_of(self, id_: str, provider: str, session: str) -> tuple[str, str, float]:
        """Its repository, its branch and when it last did something, as they were known last."""
        listed = self._known(id_, "list", _LISTED) if id_ in self._machines else _Kept()
        for each in listed.told.get("sessions", ()):
            if (each["provider"], each["id"]) == (provider, session):
                return each.get("repository", ""), each.get("branch", ""), each["updated"]
        return "", "", 0

    def read(
        self,
        id_: str,
        provider: str,
        session: str,
        after: int | None,
        before: int | None,
        wait: int = 0,
        *,
        far: bool = False,
    ) -> dict[str, Any]:
        """A piece of what was said. What comes after is waited for up to `wait` seconds.

        With `far`, what was before comes in the largest pieces there are.
        """
        asked = {"after": after, "before": before, "wait": min(wait, _WAITED), "far": far}
        told = self.ask(id_, "read", provider=provider, id=session, **asked)
        return self.dressed(id_, told)

    def dressed(self, id_: str, told: dict[str, Any]) -> dict[str, Any]:
        """With what only this side knows of the session."""
        if told["session"]:
            one = told["session"] | {"machine": id_}
            told["session"] = (
                _shown(one)
                | {
                    "is_archived": is_away(
                        self.archive.marks(),
                        one,
                        is_merged=self._stows(one["project"])
                        and _is_merged(_told_of(self.pulls(), one)),
                    )
                }
                | labelled(self.labels.all(), one)
            )
            told["session"] |= self.names.named([told["session"]])[0]
            if any(each["kind"] == "mail" for each in told["items"]):
                told["items"] = self.mail_in(told["session"], told["items"])
        return told

    def picture(
        self, id_: str, provider: str, session: str, picture: str, width: int
    ) -> tuple[bytes, str]:
        """A picture of a message and its type."""
        told = self.ask(id_, "picture", provider=provider, id=session, picture=picture, width=width)
        if told["type"] not in _PICTURES:
            raise ConfigError("there is no such picture")
        return base64.b64decode(told["data"]), told["type"]

    def use(self, id_: str, provider: str, session: str, use: str) -> dict[str, Any]:
        """What one tool was asked for there, and what came of it."""
        return self.ask(id_, "use", provider=provider, id=session, use=use)

    def tasks(self, id_: str, provider: str, session: str) -> dict[str, Any]:
        """What the agent wants to do there, and how far it is."""
        return self.ask(id_, "tasks", provider=provider, id=session)

    def changes(self, id_: str, provider: str, session: str, scope: str) -> dict[str, Any]:
        """What is different in its folder, line by line."""
        return self.ask(id_, "changes", provider=provider, id=session, scope=scope)

    def seek(self, words: str) -> dict[str, Any]:
        """The sessions of all machines in which these words were said, and who is away."""

        def one(id_: str) -> dict[str, Any] | None:
            try:
                return self.ask(id_, "seek", words=words)
            except ConfigError:
                return None

        told = dict(zip(self._machines, self._pool.map(one, self._machines), strict=True))
        found = [
            _shown(each | {"machine": id_}) | {"places": each["places"]}
            for id_, said in told.items()
            for each in (said or {}).get("found", ())
        ]
        labels = self.labels.all()
        found = [each | labelled(labels, each) for each in found]
        found = [each | name for each, name in zip(found, self.names.named(found), strict=True)]
        return {
            "found": sorted(found, key=lambda each: -each["updated"]),
            "away": [id_ for id_, said in told.items() if said is None],
            "is_whole": all(said is None or said["is_whole"] for said in told.values()),
        }

    def name(self, id_: str, talk: Talk) -> None:
        """Give it a name by the rules, in place of the one it has."""
        told = self.ask(id_, "read", provider=talk.provider, id=talk.id)
        if not told["session"]:
            raise ConfigError("there is no such session")
        said = [e["text"][:_EACH] for e in told["items"] if e["kind"] == "user" and e.get("text")]
        self.names.again(told["session"] | {"machine": id_}, said[-_HEARD:])
        label = self.labels.of(id_, talk.provider, talk.id)
        # What its owner called it would count more.
        cleared = label.model_copy(update={"label": "", "category": ""})
        self.labels.put(id_, talk.provider, talk.id, cleared)

    def begin(self, id_: str, wish: Begin, provider: str = "", session: str = "") -> str:
        if session and wish.copied and {provider, wish.provider or provider} != {"claude"}:
            # Only Claude Code copies a session, and only for itself. Any other is told of it.
            after = Talk(provider=provider, id=session)
            update = {"after": after, "provider": wish.provider or provider}
            wish, provider, session = wish.model_copy(update=update), "", ""
        if not session:
            usual = choices.usual(id_)
            if wish.local:
                wish = wish.model_copy(update={"provider": "claude", "name": "", "effort": ""})
            wish = wish.model_copy(update={"provider": wish.provider or usual.provider})
            if not (wish.name or wish.local) and wish.provider == usual.provider:
                update = {"name": usual.name, "effort": wish.effort or usual.effort}
                wish = wish.model_copy(update=update)
        given = wish.model_dump(include={"text", "mode", "name", "effort", "chrome", "ready"}) | {
            "copy": wish.copied and bool(session),
            "again": wish.again and bool(session),
            "later": wish.waits,
        }
        if wish.local and not session:
            server = self._server_of(id_, wish.local)
            context = next(each.context for each in server.models if each.name == wish.local)
            given["local"] = {"url": server.url, "model": wish.local, "context": context}
        if wish.aside:
            given["text"] = f"{wish.text}\n\n{_ASIDE}".strip()
        home = "" if self._find(id_).host else choices.home()
        if wish.after and not session:
            given |= self._taking_over(id_, wish, wish.after, given["text"])
        else:
            given |= self._going_on(id_, session) if session else self._placed(id_, wish)
        given["sent"] = [self._carry(id_, token) for token in wish.files]
        given |= {"id": session, "home": home, "provider": provider or wish.provider}
        project = self._project(id_, session or (wish.after.id if wish.after else ""), wish)
        given["kit"] = kit.load().given(project, wish.switches)
        made = self._begun(id_, given, is_new=wish.copied or not session)
        if wish.aside:
            self.archive.put_aside(id_, given["provider"], made)
        elif session:
            self.archive.take_in(id_, given["provider"], made)
        return made

    def _begun(self, id_: str, given: dict[str, Any], *, is_new: bool = False) -> str:
        """Have the machine begin with it. Gives the session, which others can write to then."""
        provider, made = given["provider"], ""
        key = self.key_of(id_, provider, "" if is_new else given["id"])
        talk = {"program": self._talk, "key": key} if key else None
        try:
            told = self.ask(id_, "begin", **given, guard=self._guard, host=self._host, talk=talk)
            made = told["id"]
        finally:
            if key:
                self.keyed(key, id_, provider, made)
        if not given.get("ready"):
            self._kept[id_, "list"].asked = float("-inf")
            self.at_work(id_)
        return made

    def hand_mail(self, id_: str, talk: Talk, text: str) -> None:
        """Give a session what another one wrote to it. It works on exactly as it did."""
        given = {"text": text, "mode": "", "mail": True, "id": talk.id, "provider": talk.provider}
        given["kit"] = kit.load().given(self._project(id_, talk.id), None)
        self._begun(id_, given | self._going_on(id_, talk.id))

    def collect(
        self, id_: str, answers: list[dict[str, Any]], strangers: list[str]
    ) -> dict[str, Any]:
        """Bring answers to sessions that wrote to others, and wait until one writes again."""
        return self.ask(id_, "collect", wait=_GATHERED, answers=answers, strangers=strangers)

    def _carry(self, id_: str, token: str) -> str:
        """Bring a file to where the session works. Gives its place there."""
        path = self._sent.find(token)
        data = base64.b64encode(path.read_bytes()).decode()
        return self.ask(id_, "keep", token=token, name=path.name, data=data)["path"]

    def commands(self, id_: str, folder: str, session: str) -> dict[str, Any]:
        """What can be written after a `/` there, in the words of the program itself."""
        one = self._listed(id_, session)
        home = one["home"] if one else "" if self._find(id_).host else choices.home()
        return self.completing.commands(id_, folder, home)

    def files(self, id_: str, folder: str, words: str) -> dict[str, Any]:
        """The files of a folder that are meant most likely."""
        self._find(id_)
        return self.completing.files(id_, folder, words)

    def rests(self, id_: str, provider: str, session: str) -> bool:
        """Wait a while for a session to be done with what it does. Whether it is."""
        return self.ask(id_, "rests", provider=provider, id=session, wait=_WAITED)["rests"]

    def _listed(self, id_: str, session: str) -> dict[str, Any] | None:
        sessions = self._kept[id_, "list"].told.get("sessions", ()) if session else ()
        return next((each for each in sessions if each["id"] == session), None)

    def holds(self, id_: str, session: str = "") -> str:
        """Why nothing is begun on a machine now, as far as is known. Empty: nothing."""
        listed = self._known(id_, "list", _LISTED)
        if listed.problem:
            return listed.problem
        one = self._listed(id_, session)
        if one and one["is_running"] and one["is_ours"]:
            # What is said to one that works makes it no more work.
            return ""
        sessions = listed.told.get("sessions", ())
        going = sum(each["is_running"] for each in sessions if each["is_ours"])
        return "enough sessions work there" if going >= self._find(id_).at_once else ""

    def works(self, id_: str, session: str) -> bool:
        """Whether it goes on, asked now. Not where the machine does not say."""
        if id_ not in self._machines:
            return False
        kept = self._kept[id_, "list"]
        self._renew(id_, "list", kept)
        sessions = () if kept.problem else kept.told.get("sessions", ())
        return any(each["is_running"] for each in sessions if each["id"] == session)

    def check(self, id_: str, wish: Begin, command: str, patience: int) -> dict[str, Any]:
        """Run a command where a new session would begin, and say how it ended."""
        place = self._placed(id_, wish.model_copy(update={"apart": False}))
        asked = {"folder": place["folder"], "repository": wish.repository}
        return self.ask(id_, "check", **asked, command=command, patience=patience)

    def _placed(self, id_: str, wish: Begin) -> dict[str, Any]:
        """Where a new session works, by the rules of its project."""
        around = self._known(id_, "around", _KNOWN).told
        listed = next(
            (each for each in around.get("folders", ()) if each["folder"] == wish.folder), None
        )
        if not around:
            raise Busy("this machine has not said yet what it has")
        if not wish.repository and listed is None:
            raise ConfigError("this folder is not known on that machine; look again in a moment")
        repo = wish.repository.rpartition("/")[2] or listed["project"]
        project, is_alone = self.project_of(wish.repository or repo)
        rules, root = conventions.of(project), around["root"]
        checkout = wish.folder
        if not checkout:
            # One that lies elsewhere is used where it is, rather than cloned a second time.
            there = [each for each in around["folders"] if each["is_main"] and each["name"] == repo]
            wanted = rules.place(root, project, repo, is_alone=is_alone)
            checkout = there[0]["folder"] if there else wanted
        given = {"folder": checkout, "repository": wish.repository, "rules": rules.told()}
        given |= {"checks": rules.guarded()}
        if not wish.apart:
            return given
        work = wish.work or Work(topic=f"session-{dt.datetime.now():%m%d-%H%M%S}")
        if work.type not in rules.types:
            raise ConfigError(f"a branch is one of {', '.join(rules.types)}")
        if not work.scope and rules.scope == "required":
            raise ConfigError("a branch needs a scope here")
        branch = rules.name(repo, work)
        tree = rules.tree(checkout, root, project, repo, work)
        return given | {"tree": tree, "branch": branch, "rules": rules.told(branch)}

    def _taking_over(self, id_: str, wish: Begin, after: Talk, text: str) -> dict[str, Any]:
        """Where the other session works, and what was said there last."""
        told = self.ask(id_, "read", provider=after.provider, id=after.id)
        if not told["session"]:
            raise ConfigError("there is no such session")
        items = told["items"]
        if wish.again:
            last = max((n for n, e in enumerate(items) if e["kind"] == "user"), default=None)
            if last is None:
                raise ConfigError("nothing was asked in this session yet")
            text, items = f"{items[last].get('text', '')}\n\n{text}", items[:last]
        said = [
            f"{'Owner' if each['kind'] == 'user' else 'Agent'}: {each['text']}"
            for each in items
            if each["kind"] in ("user", "text") and each.get("text")
        ]
        begins = (
            "You answer beside a session that another agent has in this folder."
            if wish.aside
            else "You take over a session that another agent had in this folder. Look at the state "
            "of the files before you go on."
        )
        text = (
            f"{begins} What was said there last:\n\n"
            + "\n\n".join(said)[-_HANDED:]
            + f"\n\nWhat the owner says now:\n\n{text}"
        )
        return self._going_on(id_, after.id) | {"folder": told["session"]["folder"], "text": text}

    def _going_on(self, id_: str, session: str) -> dict[str, Any]:
        one = self._listed(id_, session)
        repo = one["project"] if one else ""
        rules = conventions.of(self.project_of(repo)[0])
        return {"rules": rules.told(), "checks": rules.guarded()}

    def _project(self, id_: str, session: str, wish: Begin | None = None) -> str:
        """Whose switches count for a session, or for one that is to begin."""
        one = self._listed(id_, session)
        if one:
            return self.project_of(one["project"])[0]
        if wish is None or not (wish.repository or wish.folder):
            return ""
        around = self._known(id_, "around", _KNOWN).told.get("folders", ())
        name = next((each["project"] for each in around if each["folder"] == wish.folder), "")
        return self.project_of(wish.repository or name)[0]

    def kit(self, id_: str) -> dict[str, Any]:
        """Which MCP servers and skills a machine has, as it said last."""
        # It counts for a few seconds at a time, until it has been through all there is.
        is_done = self._kept[id_, "kit"].told.get("is_counted", True)
        kept = self._known(id_, "kit", _KNOWN if is_done else _LISTED)
        return {"machine": id_, "problem": kept.problem, "is_asked": bool(kept.told)} | kept.told

    def look_at_kit(self, *, again: bool = False) -> None:
        """Ask all machines again the next time. `again`: not from what they remember."""
        for id_ in self._machines:
            self._kept[id_, "kit"].asked = float("-inf")
        if again:
            self._looks_again = set(self._machines)

    def lay(self, id_: str, deed: str, **given: Any) -> dict[str, Any]:
        """Bring a machine to what is kept for all, or take from it what is to be kept."""
        return self.ask(id_, deed, self._lay_script, **given)

    def answer(self, id_: str, session: str, said: Verdict) -> None:
        """Tell a session what its owner says to what it asked."""
        self.ask(id_, "answer", id=session, **said.model_dump())
        self._kept[id_, "list"].asked = float("-inf")

    def flow(self, id_: str, talk: Talk, after: int) -> tuple[list[str], str]:
        """What to run, with which words, to hear of a session at once."""
        given = {"provider": talk.provider, "id": talk.id, "after": after}
        return self._shells[id_](_THERE), self._told("flow", homes=self._homes(id_), **given)

    def _homes(self, id_: str) -> list[str]:
        return [""] if self._find(id_).host else list(choices.homes().values())

    def stop(self, id_: str, session: str) -> None:
        self.ask(id_, "stop", id=session)
        self._kept[id_, "list"].asked = float("-inf")

    def _find(self, id_: str) -> Machine:
        if id_ not in self._machines:
            raise ConfigError("there is no such machine")
        return self._machines[id_]

    def listed(self, id_: str) -> list[dict[str, Any]]:
        """The sessions of one machine as they were known last, and whether each is put away."""
        self._find(id_)
        found = self._known(id_, "list", _LISTED).told.get("sessions", ())
        marks = self.archive.marks()
        return [each | {"is_archived": is_away(marks, each | {"machine": id_})} for each in found]

    def look(self, patience: float) -> None:
        """Have every machine say again which sessions it has, and wait a little for that."""
        asked = [self._known(id_, "list", _JUST) for id_ in self._machines]
        until = time.monotonic() + patience
        while any(each.is_asking for each in asked) and time.monotonic() < until:
            time.sleep(0.05)

    def forget(self, id_: str) -> None:
        """Ask again what there is, because something was changed there."""
        self._kept[id_, "around"].asked = float("-inf")

    def _known(self, id_: str, deed: str, fresh: float) -> _Kept:
        kept = self._kept[id_, deed]
        with self._lock:
            if not kept.is_asking and time.monotonic() - kept.asked > fresh:
                kept.is_asking, kept.asked = True, time.monotonic()
                self._pool.submit(self._renew, id_, deed, kept)
        return kept

    def _renew(self, id_: str, deed: str, kept: _Kept) -> None:
        try:
            kept.told, kept.problem = self.ask(id_, deed, **self._also(id_, deed)), ""
        except ConfigError as error:
            kept.problem = str(error)
        finally:
            kept.is_asking = False

    def _also(self, id_: str, deed: str) -> dict[str, Any]:
        if deed != "kit":
            return {}
        wanted = {name for each in kit.load().servers for name in each.wants}
        is_again = id_ in self._looks_again
        self._looks_again.discard(id_)
        return {"also": self._kit_script, "wanted": sorted(wanted), "again": is_again}

    def _told(self, deed: str, also: str = "", **given: Any) -> str:
        script = f"{self._script}{_JOINED}{also}" if also else self._script
        return f"{script}\n\nmain({json.dumps({'do': deed} | given)!r})\n"

    def folders(self, id_: str) -> set[str]:
        """The checkouts of a machine, by where they lie."""
        self._find(id_)
        around = self._known(id_, "around", _KNOWN).told
        if not around:
            raise Busy("this machine has not said yet what it has")
        return {each["folder"] for each in around["folders"]}

    def folder_of(self, id_: str, talk: Talk) -> str:
        """Where a session works. Most are known, and only one from long ago is looked for."""
        self._find(id_)
        for each in self._known(id_, "list", _LISTED).told.get("sessions", ()):
            if (each["provider"], each["id"]) == (talk.provider, talk.id):
                return each["folder"]
        told = self.ask(id_, "read", provider=talk.provider, id=talk.id)
        if not told["session"]:
            raise ConfigError("there is no such session")
        return told["session"]["folder"]

    def ask(self, id_: str, deed: str, also: str = "", **given: Any) -> dict[str, Any]:
        """Let a machine do something of what `there.py` knows, and give what it says. `also` is
        more that it is to know for this, which finds `there.py` by its name."""
        machine = self._find(id_)
        answer = run(
            # The words go in by standard input, where no list of processes shows them.
            self._shells[id_](_THERE),
            cwd=Path.home(),
            timeout=_PATIENCES.get(deed, _PATIENCE),
            env=environment("SSH_AUTH_SOCK"),
            stdin=self._told(deed, also, homes=self._homes(id_), roots=machine.code, **given),
        )
        try:
            told = json.loads(answer.stdout.strip().rpartition("\n")[2])
        except ValueError:
            raise Silent("this machine does not answer") from None
        if "refused" in told:
            raise (Busy if told.get("busy") else ConfigError)(told["refused"])
        return told


def _told_of(
    pulls: Mapping[tuple[str, str], Record], session: Mapping[str, Any]
) -> dict[str, Any] | None:
    place = (session.get("repository", "").casefold(), session.get("branch", ""))
    found = pulls.get(place)
    return found.model_dump(mode="json") if found else None


def _is_merged(pull: Mapping[str, Any] | None) -> bool:
    return pull is not None and pull["state"] == "merged"


def _shown(session: dict[str, Any]) -> dict[str, Any]:
    """Without the folder of the account, which nobody has to know."""
    return {name: value for name, value in session.items() if name != "home"}
