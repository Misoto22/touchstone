"""The simulators of this machine: which there are, starting, looking, touching, removing."""

import json
import plistlib
import re
import time
from pathlib import Path
from typing import Any, Literal

from pydantic import Field

from touchstone.command import Result, environment, run
from touchstone.config import ConfigError
from touchstone.control.hands import Hands
from touchstone.control.jobs import Job, Jobs
from touchstone.control.shells import Shell, Shells
from touchstone.kept import Kept
from touchstone.records import Record

Kind = Literal["iphone", "ipad", "tv", "watch", "vision"]
_KINDS: dict[str, Kind] = {
    **{"iPhone": "iphone", "iPad": "ipad", "Apple-TV": "tv"},
    **{"Apple-Watch": "watch", "Apple-Vision": "vision"},
}
#: The systems whose screen can be looked at, and what builds for them.
_SEEN = ("iOS", "tvOS")
_BUTTONS = {
    "iOS": ("home", "turn"),
    "tvOS": ("up", "down", "left", "right", "select", "menu", "play", "home"),
}
#: Seconds the list of them counts.
_FRESH = 1.5
#: Seconds for which what is known of one counts while its screen is looked at.
_KNOWN = 10
#: What the looking itself installs, and what tests do.
_OURS = ("hands.host", ".xctrunner")
_LINK = re.compile(r"^[a-z][a-z0-9+.-]*:\S+$", re.IGNORECASE)


class Simulator(Record):
    udid: str
    name: str
    kind: Kind
    #: Such as `iOS` and `27.3`.
    platform: str
    version: str
    is_on: bool
    #: Whether its screen can be seen and touched from here.
    is_open: bool
    #: What is around its screen, once it has been drawn.
    shell: Shell | None = None


class Model(Record):
    """Of what a new simulator can be made."""

    id: str
    name: str
    kind: Kind


class System(Record):
    id: str
    name: str
    models: tuple[Model, ...]


class Installed(Record):
    id: str
    name: str
    version: str


class Wish(Record):
    """What the app sends. Which fields matter depends on the action."""

    #: Of a touch: shares of the screen from its top left corner, and the second.
    path: tuple[tuple[float, float, float], ...] = Field(default=(), max_length=200)
    text: str = Field(default="", max_length=2000)
    button: str = ""
    #: Of an installed app.
    app: str = ""
    url: str = Field(default="", max_length=2000)


class New(Record):
    name: str = Field(min_length=1, max_length=60)
    model: str
    system: str


class Simulators:
    def __init__(self, jobs: Jobs) -> None:
        self._jobs = jobs
        self._hands = Hands()
        self.shells = Shells()
        self._seen: dict[str, tuple[float, Simulator]] = {}
        #: The list is asked for from Xcode, which takes longer than the phone wants to wait.
        self.known = Kept(lambda _: self.all(), fresh=_FRESH, at_once=1, kind=tuple[Simulator, ...])

    def all(self) -> tuple[Simulator, ...]:
        """Those that run first, then by what they are."""
        found = []
        for runtime, devices in _ctl_json("list", "devices", "available")["devices"].items():
            platform, version = _system(runtime)
            for device in devices:
                model = device.get("deviceTypeIdentifier", "")
                kind = _kind(model)
                if kind:
                    found.append(
                        Simulator(
                            udid=device["udid"],
                            name=device["name"],
                            kind=kind,
                            platform=platform,
                            version=version,
                            is_on=device["state"] in ("Booted", "Booting"),
                            is_open=platform in _SEEN,
                            shell=self.shells.of(model),
                        )
                    )
        order = tuple(_KINDS.values())
        found.sort(key=lambda each: (not each.is_on, order.index(each.kind), each.name))
        return tuple(found)

    def find(self, udid: str) -> Simulator:
        for each in self.all():
            if each.udid == udid:
                return each
        raise ConfigError("there is no such simulator")

    def systems(self) -> tuple[System, ...]:
        """What a new one can be made of."""
        return tuple(
            System(
                id=each["identifier"],
                name=each["name"],
                models=tuple(
                    Model(id=model["identifier"], name=model["name"], kind=kind)
                    for model in each.get("supportedDeviceTypes", ())
                    if (kind := _kind(model["identifier"]))
                ),
            )
            for each in reversed(_ctl_json("list", "runtimes", "available")["runtimes"])
        )

    def create(self, new: New) -> str:
        made = _ctl("create", new.name, new.model, new.system)
        return made.stdout.strip()

    def apps(self, udid: str) -> tuple[Installed, ...]:
        """What was installed on it, without what Apple ships."""
        self.find(udid)
        listed = _ctl("listapps", udid).stdout.encode()
        plain = run(
            ["plutil", "-convert", "xml1", "-o", "-", "-"],
            cwd=Path.home(),
            stdin=listed.decode(),
            timeout=20,
        )
        found = [
            Installed(
                id=id_,
                name=str(each.get("CFBundleDisplayName") or each.get("CFBundleName") or id_),
                version=str(each.get("CFBundleShortVersionString") or ""),
            )
            for id_, each in plistlib.loads(plain.stdout.encode()).items()
            if each.get("ApplicationType") == "User" and not id_.endswith(_OURS)
        ]
        return tuple(sorted(found, key=lambda each: each.name.casefold()))

    def picture(self, udid: str, width: int) -> bytes:
        each = self._on(udid)
        if each.is_open:
            return self._hands.ask(udid, each.platform, {"act": "look", "width": width})
        raise ConfigError("this kind of simulator cannot be looked at from here")

    def act(self, udid: str, action: str, wish: Wish) -> Job | None:
        """One thing for one simulator. What takes long becomes a job."""
        each = self._known(udid)
        if action not in ("touch", "type", "press"):
            self._seen.pop(udid, None)
        match action:
            case "start":
                return self._begin(Job("start", each.name, udid), lambda job: self.start(job, udid))
            case "stop":
                self._hands.stop(udid)
                _ctl("shutdown", udid, unless="current state: Shutdown")
            case "erase":
                self._off(udid)
                _ctl("erase", udid)
            case "remove":
                self._off(udid)
                _ctl("delete", udid)
            case "touch" if wish.path and each.platform == "iOS":
                self._ask(udid, {"act": "touch", "path": wish.path})
            case "type" if wish.text and each.platform == "iOS":
                self._ask(udid, {"act": "type", "text": wish.text})
            case "press" if wish.button in _BUTTONS.get(each.platform, ()):
                self._ask(udid, {"act": wish.button})
            case "open" if wish.app:
                _ctl("launch", udid, self._installed(udid, wish.app))
            case "close" if wish.app:
                _ctl("terminate", udid, self._installed(udid, wish.app), unless="found nothing")
            case "uninstall" if wish.app:
                _ctl("uninstall", udid, self._installed(udid, wish.app))
            case "visit" if _LINK.match(wish.url):
                _ctl("openurl", udid, wish.url)
            case _:
                raise ConfigError("this simulator cannot do that")
        return None

    def start(self, job: Job, udid: str) -> bool:
        """Until it is ready to be used."""
        job.detail = "starting"
        env = environment("DEVELOPER_DIR")
        if not job.run(["xcrun", "simctl", "bootstatus", udid, "-b"], env=env):
            return False
        job.detail = ""
        return True

    def _begin(self, job: Job, work: Any) -> Job:
        begun = self._jobs.begin(job, work)
        if begun is None:
            raise ConfigError("something is being done with this simulator already")
        return begun

    def _ask(self, udid: str, wish: dict[str, Any]) -> None:
        self._hands.ask(udid, self._on(udid).platform, wish)

    def _on(self, udid: str) -> Simulator:
        each = self._known(udid)
        if not each.is_on:
            raise ConfigError("this simulator is off")
        return each

    def _known(self, udid: str) -> Simulator:
        """Asked several times a second, so that what was true a moment ago has to do."""
        at, each = self._seen.get(udid, (0.0, None))
        if each is None or time.monotonic() - at > _KNOWN:
            each = self.find(udid)
            self._seen[udid] = (time.monotonic(), each)
        return each

    def _off(self, udid: str) -> None:
        self._hands.stop(udid)
        _ctl("shutdown", udid, unless="current state: Shutdown")

    def _installed(self, udid: str, app: str) -> str:
        if app not in {each.id for each in self.apps(udid)}:
            raise ConfigError("this app is not installed there")
        return app

    def close(self) -> None:
        self._hands.close()


def _ctl(*arguments: str, unless: str = "") -> Result:
    """`unless`: what it says when there was nothing to do."""
    done = run(
        ["xcrun", "simctl", *arguments],
        cwd=Path.home(),
        timeout=60,
        env=environment("DEVELOPER_DIR"),
    )
    if not done.ok and not (unless and unless in done.stderr):
        raise ConfigError(done.tail(200) or "the simulator did not do that")
    return done


def _ctl_json(*arguments: str) -> dict[str, Any]:
    return json.loads(_ctl(*arguments, "--json").stdout)


def _kind(model: str) -> Kind | None:
    name = model.rpartition(".")[2]
    return next((kind for start, kind in _KINDS.items() if name.startswith(start)), None)


def _system(runtime: str) -> tuple[str, str]:
    platform, _, version = runtime.rpartition(".")[2].partition("-")
    return platform, version.replace("-", ".")
