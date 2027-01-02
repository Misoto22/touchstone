"""Who offers models: how much of each subscription is used, and which models there are.

Each is asked through the official program of its maker, which costs no tokens. Every
machine has logins of its own, so each is asked there too.
"""

import contextlib
import datetime as dt
import json
import re
import shlex
import subprocess
import threading
import time
from collections.abc import Callable, Mapping
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from pathlib import Path
from typing import Any
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

from touchstone import choices
from touchstone.command import Result, environment, run
from touchstone.control.settings import Machine
from touchstone.engines import event
from touchstone.engines.claude import login
from touchstone.records import Record

#: Seconds an answer about a subscription counts, and one about the list of models.
_FRESH, _LISTED = 120, 6 * 3600
#: The same about a subscription on another machine, which takes longer to ask.
_FRESH_THERE = 300
_PATIENCE = 40
#: Where the programs are, for a shell that was not started by a person.
_PATH = 'PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:$PATH"; '
#: What is said there when a program is missing. Not every machine hands on how a command ended.
_MISSING = "touchstone: missing"
#: How `ssh` ends when it has not reached the machine.
_AWAY = 255
_MONTHS = ("jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec")
_WINDOW = re.compile(r"^(Current [^:\n]+): (\d+)% used(?:.*?resets ([^\n]+))?$", re.MULTILINE)
_RESET = re.compile(
    r"(?:(?P<month>[A-Za-z]{3})\w* (?P<day>\d+) at )?(?P<hour>\d+)(?::(?P<minute>\d+))?"
    r"(?P<half>[ap]m) \((?P<zone>[\w/+-]+)\)"
)
_EFFORTS = ("low", "medium", "high", "xhigh", "max", "ultra")


class Window(Record):
    name: str
    #: From 0 to 1.
    used: float
    resets: str | None = None


class Offer(Record):
    """A model that can be chosen."""

    name: str
    title: str
    efforts: tuple[str, ...] = ()


class Account(Record):
    """One of several logins on the machine this runs on. What is missing is not known."""

    id: str
    name: str
    is_on: bool
    problem: str = ""
    plan: str = ""
    at: str | None = None
    is_signed_in: bool | None = None
    windows: tuple[Window, ...] = ()


class There(Record):
    """One provider on one machine. What is missing is not known."""

    machine: str
    name: str
    #: The login that works there, and what its owner calls it, if anything.
    account: str = choices.USUAL
    account_name: str = ""
    #: Why nothing newer is known, or why it cannot be used there.
    problem: str = ""
    at: str | None = None
    plan: str = ""
    is_installed: bool | None = None
    is_signed_in: bool | None = None
    windows: tuple[Window, ...] = ()


class Standing(Record):
    id: str
    name: str
    #: Why nothing newer is known, or why it cannot be used.
    problem: str = ""
    plan: str = ""
    at: str | None = None
    accounts: tuple[Account, ...] = ()
    windows: tuple[Window, ...] = ()
    models: tuple[Offer, ...] = ()
    #: The same login on every machine, this one first. The fields above are about this one.
    environments: tuple[There, ...] = ()


class Unread(RuntimeError):
    """A program did not say what it was asked. The message is ours."""


class NotInstalled(Unread):
    def __init__(self, program: str) -> None:
        super().__init__(f"the {program} CLI is not installed")


class NotSignedIn(Unread):
    def __init__(self, program: str) -> None:
        super().__init__(f"the {program} CLI is not signed in")


class Away(Unread):
    def __init__(self) -> None:
        super().__init__("the machine does not answer")


@dataclass(frozen=True, slots=True)
class Place:
    """A machine, and how it runs a command. Without that it is the one this runs on."""

    machine: str = "here"
    name: str = "This computer"
    shell: Callable[[str], list[str]] | None = None

    def argv(self, *command: str) -> list[str]:
        if not self.shell:
            return list(command)
        missing = (
            f"command -v {shlex.quote(command[0])} >/dev/null || {{ echo '{_MISSING}'; exit; }}"
        )
        return self.shell(f"{_PATH}{missing}; exec {shlex.join(command)}")

    def env(self, login: dict[str, str]) -> dict[str, str]:
        """`login` is about this machine. Another one has its own."""
        return environment("SSH_AUTH_SOCK") if self.shell else environment() | login

    def ask(self, *command: str, login: dict[str, str] | None = None) -> Result:
        answer = run(
            self.argv(*command), cwd=Path.home(), timeout=_PATIENCE, env=self.env(login or {})
        )
        self.present(answer.code, answer.stdout, command[0])
        return answer

    def present(self, code: int | None, told: str, program: str) -> None:
        if code == 127 or told.strip() == _MISSING:
            raise NotInstalled(program)
        if code == _AWAY and self.shell:
            raise Away


_HERE = Place()


def environments(
    machines: Mapping[str, Machine], shells: Mapping[str, Callable[[str], list[str]]]
) -> tuple[Place, ...]:
    """The machines of the owner, the one this runs on first, which is there in any case."""
    here = [Place(id_, each.name) for id_, each in machines.items() if not each.host][:1]
    others = [Place(id_, each.name, shells[id_]) for id_, each in machines.items() if each.host]
    return (*(here or [_HERE]), *others)


_CLAUDE = tuple(
    Offer(name=name, title=title, efforts=_EFFORTS[:5])
    for name, title in (
        ("claude-fable-5-2", "Fable 5.2"),
        ("claude-opus-5-6", "Opus 5.6"),
        ("claude-sonnet-5-6", "Sonnet 5.6"),
        ("claude-haiku-5-5", "Haiku 5.5"),
    )
)


def _claude(place: Place, home: str | None = None) -> Standing:
    """`home` is the folder of another account than the one that works now."""
    account = login(choices.home() if home is None else home)
    answer = place.ask(
        *("claude", "--print", "/usage", "--output-format", "json"),
        *("--setting-sources", "", "--no-session-persistence"),
        login=account,
    )
    windows = _claude_windows(
        str(event(answer.stdout).get("result") or ""), dt.datetime.now(dt.UTC)
    )
    # It is printed over several lines, and names the owner, which is not taken.
    told = event(place.ask("claude", "auth", "status", login=account).stdout.replace("\n", " "))
    if told.get("loggedIn") is False:
        raise NotSignedIn("claude")
    if not windows:
        raise Unread("the claude CLI does not say how much is used")
    plan = str(told.get("planTier") or told.get("subscriptionType") or "").replace("_", " ")
    return Standing(id="claude", name="Claude", plan=plan, windows=windows)


def _claude_windows(text: str, now: dt.datetime) -> tuple[Window, ...]:
    return tuple(
        Window(name=_short(name), used=int(used) / 100, resets=_resets(resets, now))
        for name, used, resets in _WINDOW.findall(text)
    )


def _short(name: str) -> str:
    """`Current week (all models)` is the week, and one of a model its name."""
    inside = re.search(r"\((.+)\)", name)
    span = "Week" if "week" in name else "5 hours"
    return span if not inside or inside[1] == "all models" else f"{span}, {inside[1]}"


def _resets(text: str, now: dt.datetime) -> str | None:
    told = _RESET.search(text or "")
    if not told:
        return None
    try:
        here = now.astimezone(ZoneInfo(told["zone"]))
        hour = int(told["hour"]) % 12 + (12 if told["half"] == "pm" else 0)
        at = here.replace(hour=hour, minute=int(told["minute"] or 0), second=0, microsecond=0)
        if told["month"]:
            month = _MONTHS.index(told["month"].lower()) + 1
            at = at.replace(month=month, day=int(told["day"]))
            # No year is said. Nothing resets half a year ago.
            if at < here - dt.timedelta(days=180):
                at = at.replace(year=at.year + 1)
        elif at < here:
            at += dt.timedelta(days=1)
    except ValueError, ZoneInfoNotFoundError:
        return None
    return at.astimezone(dt.UTC).isoformat()


def _codex(place: Place) -> Standing:
    told = _asked_codex(place, ("account/rateLimits/read", None))[0]
    limits = told.get("rateLimits") or {}
    windows = tuple(
        Window(
            name=_span(each.get("windowDurationMins") or 0),
            used=each.get("usedPercent", 0) / 100,
            resets=_moment(each.get("resetsAt")),
        )
        for each in (limits.get("primary"), limits.get("secondary"))
        if each
    )
    if not windows:
        raise NotSignedIn("codex")
    return Standing(
        id="codex", name="ChatGPT", plan=str(limits.get("planType") or ""), windows=windows
    )


def _codex_models() -> tuple[Offer, ...]:
    told = _asked_codex(_HERE, ("model/list", {}))[0]
    return tuple(
        Offer(
            name=each.get("model") or each["id"],
            title=each.get("displayName") or each.get("model") or each["id"],
            efforts=tuple(
                name
                for name in _EFFORTS
                if name in {one["reasoningEffort"] for one in each["supportedReasoningEfforts"]}
            ),
        )
        for each in told.get("data", ())
    )


def _asked_codex(place: Place, *questions: tuple[str, Any]) -> list[dict[str, Any]]:
    """The program answers only while its input stays open."""
    try:
        process = subprocess.Popen(
            place.argv("codex", "app-server"),
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
            cwd=Path.home(),
            env=place.env(environment("CODEX_HOME")),
        )
    except OSError:
        raise NotInstalled("codex") from None
    timer = threading.Timer(_PATIENCE, process.kill)
    timer.start()
    client = {"clientInfo": {"name": "touchstone", "version": "1"}}
    answers = []
    try:
        for at, (method, given) in enumerate((("initialize", client), *questions)):
            asked = {"id": at, "method": method} | ({} if given is None else {"params": given})
            process.stdin.write(json.dumps(asked) + "\n")
            process.stdin.flush()
            told = {}
            for line in process.stdout:
                place.present(None, line, "codex")
                if (told := event(line)).get("id") == at:
                    break
            else:
                # Its output has ended, and so does the program, which says why.
                told = {}
                place.present(process.wait(timeout=5), "", "codex")
            if "result" not in told:
                raise Unread("the codex CLI does not say how much is used; is it signed in?")
            answers.append(told["result"])
            if not at:
                process.stdin.write('{"method": "initialized"}\n')
    except OSError, subprocess.TimeoutExpired:
        # It may have ended before it was asked anything, and then has said why.
        said = process.stdout.read()
        with contextlib.suppress(subprocess.TimeoutExpired):
            # Its pipes close a little before it has ended.
            process.wait(timeout=5)
        place.present(process.returncode, said, "codex")
        raise Unread("the codex CLI ended without an answer") from None
    finally:
        timer.cancel()
        with contextlib.suppress(OSError):
            process.stdin.close()
        process.kill()
        process.communicate()
    return answers[1:]


def _gemini(place: Place) -> Standing:
    answer = place.ask("agy", "usage", "--json")
    groups = ((event(answer.stdout).get("command") or {}).get("data") or {}).get("groups") or ()
    windows = tuple(
        Window(
            name=_span({"weekly": 10080, "5h": 300}.get(each.get("window"), 0)),
            used=1 - each.get("remaining_fraction", 1),
            resets=each.get("reset_time"),
        )
        for group in groups
        # Models of other makers have an allowance of their own there, and are not used here.
        if "gemini" in group.get("name", "").casefold()
        for each in group.get("buckets") or ()
    )
    if not windows:
        listed = place.ask("agy", "models")
        if "sign in" in listed.stdout + listed.stderr:
            raise NotSignedIn("agy")
        raise Unread("the agy CLI does not say how much is used; an old one cannot")
    return Standing(id="gemini", name="Gemini", windows=windows)


def _gemini_models() -> tuple[Offer, ...]:
    answer = _HERE.ask("agy", "models")
    found: dict[str, tuple[str, list[str]]] = {}
    for name, title in re.findall(r"^(gemini-\S+)\t(.+)$", answer.stdout, re.MULTILINE):
        base, _, effort = name.rpartition("-")
        if effort in _EFFORTS:
            found.setdefault(base, (title.partition(" (")[0], []))[1].append(effort)
        else:
            found.setdefault(name, (title, []))
    return tuple(
        Offer(name=name, title=title, efforts=tuple(each for each in _EFFORTS if each in efforts))
        for name, (title, efforts) in found.items()
    )


def _grok(place: Place) -> Standing:
    answer = place.ask("grok", "usage", "--json", login=environment("GROK_HOME"))
    if "Not signed in" in answer.stderr:
        raise NotSignedIn("grok")
    told = event(answer.stdout)
    if told.get("status") == "apiKey":
        raise Unread("the grok CLI uses an API key instead of a subscription")
    if told.get("status") != "ok" or told.get("usedPercent") is None:
        raise Unread("the grok CLI does not say how much is used")
    window = Window(
        name={"weekly": "Week", "monthly": "Month"}.get(told.get("period") or "", "Limit"),
        used=told["usedPercent"] / 100,
        resets=told.get("resetsAt"),
    )
    return Standing(id="grok", name="Grok", plan=told.get("plan") or "", windows=(window,))


def _grok_models() -> tuple[Offer, ...]:
    """What it tells an editor that starts it, which begins no session."""
    asked = {"protocolVersion": 1, "clientCapabilities": {}}
    answer = run(
        ["grok", "--no-auto-update", "agent", "stdio"],
        cwd=Path.home(),
        timeout=_PATIENCE,
        env=environment("GROK_HOME"),
        stdin=json.dumps({"jsonrpc": "2.0", "id": 0, "method": "initialize", "params": asked})
        + "\n",
    )
    told = next((each for each in map(event, answer.stdout.splitlines()) if "result" in each), {})
    state = (told.get("result", {}).get("_meta") or {}).get("modelState") or {}

    def efforts(meta: dict[str, Any]) -> tuple[str, ...]:
        offered = {each.get("value") for each in meta.get("reasoningEfforts") or ()}
        return tuple(each for each in _EFFORTS if each in offered)

    return tuple(
        Offer(
            name=each["modelId"],
            title=each.get("name") or each["modelId"],
            efforts=efforts(each.get("_meta") or {}),
        )
        for each in state.get("availableModels") or ()
    )


def _span(minutes: int) -> str:
    return {10080: "Week", 300: "5 hours"}.get(minutes) or f"{minutes // 60} hours"


def _moment(seconds: int | None) -> str | None:
    return dt.datetime.fromtimestamp(seconds, dt.UTC).isoformat() if seconds else None


_ASKED: dict[str, tuple[str, Callable[[Place], Standing], Callable[[], tuple[Offer, ...]]]] = {
    "claude": ("Claude", _claude, lambda: _CLAUDE),
    "codex": ("ChatGPT", _codex, _codex_models),
    "gemini": ("Gemini", _gemini, _gemini_models),
    "grok": ("Grok", _grok, _grok_models),
}


def standing(provider: str, place: Place = _HERE) -> Standing:
    """Asked now. Raises `Unread`."""
    return _ASKED[provider][1](place)


def most_used(provider: str) -> Window | None:
    """The window with the least left, or nothing where that is not known."""
    try:
        return max(standing(provider).windows, key=lambda each: each.used)
    except Unread:
        return None


class Providers:
    """What the app is told: as it was known last, and asked again meanwhile when it is old.

    The first of `places` is the machine this runs on.
    """

    def __init__(self, places: tuple[Place, ...] = (_HERE,)) -> None:
        self._places = places
        self._known = {id_: Standing(id=id_, name=each[0]) for id_, each in _ASKED.items()}
        self._there = {
            (id_, place.machine): There(machine=place.machine, name=place.name)
            for id_ in _ASKED
            for place in places
        }
        #: The logins of Claude on this machine, also those that do not work now.
        self._logins: dict[str, There] = {}
        self._asked: dict[tuple[str, str], float] = {}
        self._listed: dict[str, float] = {}
        self._pool = ThreadPoolExecutor(
            # One machine that is away does not keep the others waiting.
            max_workers=len(_ASKED) * len(places) + 1,
            thread_name_prefix="providers",
        )
        self._lock = threading.Lock()

    def remember(self) -> Any:
        return {
            "known": {id_: each.model_dump(mode="json") for id_, each in self._known.items()},
            "there": [
                each.model_dump(mode="json") | {"of": id_} for (id_, _), each in self._there.items()
            ],
            "logins": {id_: each.model_dump(mode="json") for id_, each in self._logins.items()},
        }

    def restore(self, told: Any) -> None:
        for id_ in self._known.keys() & told["known"].keys():
            self._known[id_] = Standing.model_validate(told["known"][id_])
        for id_, each in told.get("logins", {}).items():
            self._logins[id_] = There.model_validate(each)
        for each in told["there"]:
            key = (each.pop("of"), each["machine"])
            if key in self._there:
                name = self._there[key].name
                self._there[key] = There.model_validate(each | {"name": name})

    def told(self) -> tuple[Standing, ...]:
        for id_ in self._known:
            for place in self._places:
                self._ask(id_, place)
        names, now = choices.called(), choices.account()
        for account, home in choices.homes().items():
            if account != now:
                self._ask_login(account, home)

        def there(id_: str, place: Place) -> There:
            is_one_of_many = id_ == "claude" and place.machine == self.here
            account = now if is_one_of_many else choices.USUAL
            name = names.get(choices.login(id_, place.machine, account), "")
            return self._there[id_, place.machine].model_copy(
                update={"account": account, "account_name": name}
            )

        return tuple(
            each.model_copy(
                update={
                    "accounts": self._accounts(names, now) if id_ == "claude" else (),
                    "environments": tuple(there(id_, place) for place in self._places),
                }
            )
            for id_, each in self._known.items()
        )

    @property
    def here(self) -> str:
        return self._places[0].machine

    def has(self, provider: str, machine: str, account: str) -> bool:
        """Whether there can be such a login."""
        if (provider, machine) not in self._there:
            return False
        return account == choices.USUAL or (
            provider == "claude" and machine == self.here and account in choices.homes()
        )

    def forget(self, provider: str, machine: str = "") -> None:
        """Ask again at once, because something was changed there, or here."""
        self._asked.pop((provider, machine or self._places[0].machine), None)

    def turn_to(self, account: str) -> None:
        """Another login of Claude works here now. What is known of it holds until it is asked."""
        known = self._logins.get(account)
        if known:
            self._there["claude", self.here] = known
            new = {"plan": known.plan, "windows": known.windows, "problem": known.problem}
            self._known["claude"] = self._known["claude"].model_copy(update=new | {"at": known.at})
        self.forget("claude")

    def _accounts(self, names: Mapping[str, str], now: str) -> tuple[Account, ...]:
        def one(id_: str) -> Account:
            known = self._login(id_)
            return Account(
                id=id_,
                name=names.get(choices.login("claude", self.here, id_), id_),
                is_on=id_ == now,
                **known.model_dump(include={"problem", "plan", "at", "is_signed_in", "windows"}),
            )

        return tuple(one(id_) for id_ in choices.homes())

    def _login(self, account: str) -> There:
        return self._logins.get(account) or There(machine=self.here, name=self._places[0].name)

    def _ask(self, id_: str, place: Place) -> None:
        if self._is_due((id_, place.machine), _FRESH_THERE if place.shell else _FRESH):
            self._pool.submit(self._renew, id_, place)

    def _ask_login(self, account: str, home: str) -> None:
        if self._is_due(("account", account), _FRESH_THERE):
            self._pool.submit(self._renew_login, account, home)

    def _is_due(self, key: tuple[str, str], fresh: float) -> bool:
        with self._lock:
            if time.monotonic() - self._asked.get(key, float("-inf")) < fresh:
                return False
            self._asked[key] = time.monotonic()
            return True

    def _renew_login(self, account: str, home: str) -> None:
        now = dt.datetime.now(dt.UTC).isoformat(timespec="milliseconds")
        new: Standing | Unread
        try:
            new = _claude(self._places[0], home)
        except Unread as error:
            new = error
        self._logins[account] = _renewed(self._login(account), new, now)

    def _renew(self, id_: str, place: Place) -> None:
        now = dt.datetime.now(dt.UTC).isoformat(timespec="milliseconds")
        account = choices.account()
        new: Standing | Unread
        try:
            new = standing(id_, place)
        except Unread as error:
            new = error
        if place is self._places[0] and id_ == "claude":
            self._logins[account] = _renewed(self._login(account), new, now)
            if account != choices.account():
                return  # Another one was chosen meanwhile, and is asked by itself.
        key = (id_, place.machine)
        self._there[key] = _renewed(self._there[key], new, now)
        if place is self._places[0]:
            self._renew_here(id_, new, now)

    def _renew_here(self, id_: str, new: Standing | Unread, now: str) -> None:
        before = self._known[id_]
        if isinstance(new, Unread):
            self._known[id_] = before.model_copy(update={"problem": str(new)})
            return
        models = before.models
        if time.monotonic() - self._listed.get(id_, float("-inf")) > _LISTED:
            try:
                models = _ASKED[id_][2]() or models
                self._listed[id_] = time.monotonic()
            except Unread, KeyError:
                pass  # The old list stands, and is asked for again next time.
        self._known[id_] = new.model_copy(update={"at": now, "models": models})


def _renewed(before: There, new: Standing | Unread, now: str) -> There:
    if isinstance(new, Standing):
        told = {"plan": new.plan, "windows": new.windows, "problem": "", "at": now}
        return before.model_copy(update=told | {"is_installed": True, "is_signed_in": True})
    update: dict[str, Any] = {"problem": str(new)}
    if isinstance(new, NotInstalled | NotSignedIn):
        # What an earlier login had used says nothing any more.
        is_installed = isinstance(new, NotSignedIn)
        update |= {"is_installed": is_installed, "is_signed_in": False, "at": now}
        update |= {"plan": "", "windows": ()}
    elif not isinstance(new, Away):
        update |= {"is_installed": True}
    return before.model_copy(update=update)
