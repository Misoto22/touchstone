"""What each machine is and lacks, and bringing it up to date."""

import atexit
import datetime as dt
import logging
import shlex
import shutil
import tempfile
import threading
import time
from collections.abc import Callable
from concurrent.futures import ThreadPoolExecutor
from functools import cache, partial
from importlib.resources import files
from pathlib import Path
from typing import Any, Literal

from touchstone import tailnet
from touchstone.command import environment, follow
from touchstone.config import ConfigError
from touchstone.control.jobs import Job, Jobs, to_its_end
from touchstone.control.settings import Machine
from touchstone.records import Record

_log = logging.getLogger(__name__)

Source = Literal["system", "store", "brew", "cask", "apt"]
#: What brings everything of one source up to date, for a shell. None asks anything.
#: The others need a password or a restart, and stay with whoever sits at the machine.
UPDATES: dict[str, str] = {
    "brew": "brew update && brew upgrade --formula",
    "cask": "brew update && brew upgrade --cask",
    "apt": "sudo -n apt-get update && sudo -n DEBIAN_FRONTEND=noninteractive apt-get"
    " -o Dpkg::Options::=--force-confold -y upgrade",
}
_ONE: dict[str, str] = {
    "brew": "brew upgrade --formula {}",
    "cask": "brew upgrade --cask {}",
    "apt": "sudo -n DEBIAN_FRONTEND=noninteractive apt-get"
    " -o Dpkg::Options::=--force-confold -y install --only-upgrade {}",
}
_PATH = 'export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH" HOMEBREW_NO_ENV_HINTS=1; '
#: Seconds a survey counts, and how long one may take.
_FRESH, _PATIENCE = 900, 150
#: The hour of the night in which machines are brought up to date by themselves.
_NIGHT = 4


class Tool(Record):
    name: str
    version: str
    #: The highest version on any of the machines, where this one has a lower.
    behind: str = ""


class Update(Record):
    source: Source
    name: str
    old: str
    new: str
    needs_restart: bool = False
    is_security: bool = False
    #: Whether it can be done from the app.
    is_ours: bool = False


class Graphics(Record):
    name: str
    used: float
    memory: float
    memory_total: float
    celsius: float


class Container(Record):
    name: str
    is_running: bool
    status: str
    image: str = ""
    #: The repository it was built from, and the commit, where the image says so.
    source: str = ""
    revision: str = ""
    #: What it belongs to with others, as Compose calls it.
    project: str = ""
    #: `healthy`, `unhealthy` or `starting`. Empty: it has no check of its own.
    health: str = ""
    started: str = ""


class Network(Record):
    """How a machine is connected, and roughly where. Nobody outside is asked for it."""

    #: `wifi` or `cable`. Empty: it did not say.
    kind: str = ""
    #: In the network it is in.
    address: str = ""
    #: Megabits a second of the cable, where known.
    speed: int = 0
    #: As `Europe/Berlin`.
    zone: str = ""
    tailnet: str = ""
    #: The city of the nearest relay of Tailscale, which is where it is, roughly.
    near: str = ""
    latitude: float | None = None
    longitude: float | None = None
    #: From the serving machine and back. None for that one, and where nothing answered.
    milliseconds: float | None = None
    #: The relay it goes through. Empty: straight.
    relay: str = ""


class State(Record):
    id: str
    name: str
    is_here: bool
    #: Why nothing newer is known. Empty: it answered.
    problem: str = ""
    read: str | None = None
    #: A survey goes on.
    is_asking: bool = False
    automatic: tuple[str, ...] = ()
    system: str = ""
    version: str = ""
    build: str = ""
    model: str = ""
    cores: int = 0
    memory_used: float = 0
    memory_total: float = 0
    disk_used: float = 0
    disk_total: float = 0
    load: float = 0
    booted: str | None = None
    battery: float | None = None
    needs_restart: bool = False
    graphics: Graphics | None = None
    network: Network = Network()
    tools: tuple[Tool, ...] = ()
    updates: tuple[Update, ...] = ()
    containers: tuple[Container, ...] = ()


#: The same for everything that goes to another machine.
_SSH = ("ssh", "-oBatchMode=yes", "-oConnectTimeout=8", "-oServerAliveInterval=15")


class Machines:
    def __init__(self, machines: dict[str, Machine], jobs: Jobs) -> None:
        self._machines = machines
        self._jobs = jobs
        self._states = {
            id_: State(id=id_, name=each.name, is_here=not each.host, automatic=each.automatic)
            for id_, each in machines.items()
        }
        self._asked: dict[str, float] = {}
        self._lock = threading.Lock()
        self._pool = ThreadPoolExecutor(max_workers=max(1, len(machines)))
        self._relays: dict[str, tailnet.Region] | None = None

    def remember(self) -> Any:
        return {
            id_: each.model_dump(mode="json", exclude={"is_asking", "name", "is_here", "automatic"})
            for id_, each in self._states.items()
            if each.read
        }

    def restore(self, told: Any) -> None:
        for id_ in self._states.keys() & told.keys():
            now = self._states[id_].model_dump() | told[id_]
            self._states[id_] = State.model_validate(now)

    def states(self) -> tuple[State, ...]:
        """As they were known last. What is old is asked again meanwhile."""
        for id_ in self._machines:
            self.ask(id_, fresh=_FRESH)
        return with_behind(tuple(self._states.values()))

    def ask(self, id_: str, *, fresh: float = 0) -> None:
        with self._lock:
            state, now = self._find(id_), time.monotonic()
            if state.is_asking or (id_ in self._asked and now - self._asked[id_] < fresh):
                return
            self._asked[id_] = now
            self._states[id_] = state.model_copy(update={"is_asking": True})
        self._pool.submit(self._survey, id_)

    def update(self, id_: str, source: str, name: str = "") -> Job:
        """Bring one thing up to date, or all of one source."""
        state = self._find(id_)
        if source not in UPDATES:
            raise ConfigError("this has to be done at the machine itself")
        # A name is only taken from what the machine itself said.
        if name and not any(each.source == source and each.name == name for each in state.updates):
            raise ConfigError("there is no such update")
        command = _ONE[source].format(shlex.quote(name)) if name else UPDATES[source]
        count = sum(each.source == source for each in state.updates) or 1
        title = name or f"{count} from {source}"

        def work(job: Job) -> bool:
            done = 0

            def line(text: str) -> None:
                nonlocal done
                if text.startswith(("==> Upgrading ", "Setting up ")):
                    done += 1
                    job.share = min(0.95, done / (count if not name else 2))
                    job.detail = text.removeprefix("==> ")

            ok = job.run(self._shell(id_, to_its_end(_PATH + command)), line=line, ends_itself=True)
            if ok:
                job.detail = ""
            self._asked.pop(id_, None)
            self.ask(id_)
            return ok

        return self._begin(Job("update", title, id_), work)

    def restart(self, id_: str) -> Job:
        """Only another machine: this one would take the service with it."""
        if self._find(id_).is_here:
            raise ConfigError("this machine runs Touchstone, so it is not restarted from here")
        mac = "osascript -e 'tell application \"System Events\" to restart'"
        command = f'if [ "$(uname)" = Darwin ]; then {mac}; else sudo -n systemctl reboot; fi'
        return self._begin(
            Job("restart", "Restart", id_), lambda job: job.run(self._shell(id_, command))
        )

    def keep_up(self) -> None:
        """Once a night, what the owner lets happen without being asked."""
        done: dict[str, dt.date] = {}
        while True:
            now = dt.datetime.now()
            if now.hour == _NIGHT:
                for id_, machine in self._machines.items():
                    if done.get(id_) != now.date():
                        done[id_] = now.date()
                        self._pool.submit(self._bring_up, id_, machine.automatic)
            time.sleep(600)

    def _bring_up(self, id_: str, sources: tuple[str, ...]) -> None:
        for source in sources:
            job = self.update(id_, source)
            while job.ok is None:
                time.sleep(5)

    def _begin(self, job: Job, work: Callable[[Job], bool]) -> Job:
        begun = self._jobs.begin(job, work)
        if begun is None:
            raise ConfigError("something is being done on this machine already")
        return begun

    def _find(self, id_: str) -> State:
        if id_ not in self._states:
            raise ConfigError("there is no such machine")
        return self._states[id_]

    def shells(self) -> dict[str, Callable[[str], list[str]]]:
        """How a command is run on each of them."""
        return {id_: partial(self._shell, id_) for id_ in self._machines}

    def _shell(self, id_: str, command: str) -> list[str]:
        host = self._machines[id_].host
        if not host:
            return ["/bin/sh", "-c", command]
        return [*_SSH, *_shared(), "--", host, f"/bin/sh -c {shlex.quote(command)}"]

    def is_here(self, id_: str) -> bool:
        return self._find(id_).is_here

    def by_hand(self, id_: str, command: str) -> list[str]:
        """How a command is run that somebody types into."""
        self._find(id_)
        shell = self._shell(id_, command)
        return [shell[0], "-tt", *shell[1:]] if self._machines[id_].host else shell

    def through(self, id_: str, port: int) -> list[str]:
        """What speaks with a port that only that other machine itself reaches."""
        return [*_SSH, *_shared(), "-W", f"127.0.0.1:{port}", "--", self._machines[id_].host]

    def bridge(self, id_: str, here: int, port: int) -> list[str]:
        """What lets `port` of that machine answer at `here` on this one, for as long as it runs."""
        way = f"127.0.0.1:{here}:127.0.0.1:{port}"
        # A line of its own: one that is shared would stay open after this has ended.
        alone = ("-oControlMaster=no", "-oControlPath=none", "-oExitOnForwardFailure=yes")
        return [*_SSH, *alone, "-N", "-L", way, "--", self._machines[id_].host]

    def _survey(self, id_: str) -> None:
        """What it says first is told at once. What is missing until the end stays as it was."""
        script = files(__package__).joinpath("survey.sh").read_text(encoding="utf-8")
        before, problem = self._states[id_], "it could not be asked"
        update: dict[str, object] = {}
        lines: list[str] = []

        def line(text: str) -> bool:
            word = text.rstrip()
            lines.append(word)
            if word == _SO_FAR:
                with self._lock:
                    self._states[id_] = before.model_copy(update=_first(before, lines))
            return word != "end"

        try:
            answer = follow(
                self._shell(id_, script),
                line,
                cwd=Path.home(),
                timeout=_PATIENCE,
                env=environment("SSH_AUTH_SOCK"),
            )
            if lines and lines[-1] == "end":
                update = read("\n".join(lines))
                update["network"] = self._reached(before, update["network"])
                update["read"] = _now()
                problem = ""
            elif answer.timed_out:
                problem = "it took too long to answer"
            else:
                problem = "it does not answer"
        finally:
            with self._lock:
                self._states[id_] = self._states[id_].model_copy(
                    update={**update, "problem": problem, "is_asking": False}
                )

    def _reached(self, state: State, network: object) -> Network:
        """With what Tailscale knows of it."""
        known = network if isinstance(network, Network) else Network()
        if not known.tailnet or not tailnet.program():
            return known
        try:
            if self._relays is None:
                self._relays = tailnet.regions()
            told = tailnet.read()
        except (ConfigError, ValueError) as error:
            _log.warning("%s: %s", state.id, error)
            return known
        peer = next((p for p in (told.here, *told.peers) if known.tailnet in p.addresses), None)
        region = self._relays.get(peer.relay) if peer else None
        update: dict[str, object] = {}
        if region:
            update |= {"near": region.name}
            update |= {"latitude": region.latitude, "longitude": region.longitude}
        way = None if state.is_here else tailnet.route(known.tailnet)
        if way:
            through = self._relays.get(way.relay)
            name = through.name if through else way.relay
            update |= {"milliseconds": way.milliseconds, "relay": name}
        return known.model_copy(update=update)


#: What a survey prints between what it knows at once and what it has to look for.
_SO_FAR = "so far"


def _now() -> str:
    return dt.datetime.now(dt.UTC).isoformat(timespec="milliseconds")


def _first(before: State, lines: list[str]) -> dict[str, object]:
    """What is known after the first part of a survey."""
    found = read("\n".join(lines))
    network = found["network"]
    assert isinstance(network, Network)
    # Where it stands and how far it is, is found out at the end.
    said = network.model_dump(include={"kind", "address", "speed", "zone", "tailnet"})
    update = {name: found[name] for name in found if name not in _LATER}
    return update | {
        "network": before.network.model_copy(update=said),
        "problem": "",
        "read": _now(),
    }


#: What only the second part tells.
_LATER = ("network", "tools", "updates", "containers")
#: What follows the status of a container.
_ABOUT = ("image", "source", "revision", "project", "health", "started")


def read(text: str) -> dict[str, object]:
    """What a survey says, as the fields of a `State`."""
    found: dict[str, object] = {}
    network: dict[str, Any] = {}
    tools, updates, containers = [], [], []
    for line in text.splitlines():
        word, *values = line.split("\t")
        try:
            match word, values:
                case "system", [name, version, build]:
                    found |= {"system": name, "version": version, "build": build}
                case "model", [model]:
                    found["model"] = model
                case "cores", [count]:
                    found["cores"] = int(count)
                case (("memory" | "disk"), [used, total]):
                    found |= {f"{word}_used": float(used), f"{word}_total": float(total)}
                case "load", [load]:
                    found["load"] = float(load)
                case "booted", [at]:
                    found["booted"] = dt.datetime.fromtimestamp(int(at), dt.UTC).isoformat()
                case "battery", [share]:
                    found["battery"] = int(share) / 100
                case "zone", [zone]:
                    network["zone"] = zone
                case "network", [kind, address, speed]:
                    # A virtual card says -1.
                    network |= {"kind": kind, "address": address}
                    network["speed"] = max(int(speed or 0), 0)
                case "tailnet", [address]:
                    network["tailnet"] = address
                case "gpu", [name, used, memory, total, celsius]:
                    found["graphics"] = Graphics(
                        name=name,
                        used=float(used) / 100,
                        memory=float(memory),
                        memory_total=float(total),
                        celsius=float(celsius),
                    )
                case "restart", _:
                    found["needs_restart"] = True
                case "tool", [name, version]:
                    tools.append(Tool(name=name, version=version))
                case "update", [source, name, old, new, mark]:
                    updates.append(
                        Update(
                            source=source,
                            name=name,
                            old=old,
                            new=new,
                            needs_restart=mark == "1",
                            is_security=mark == "2",
                            is_ours=source in UPDATES,
                        )
                    )
                case "container", [name, state, status, *more]:
                    about = dict(zip(_ABOUT, more, strict=False))
                    containers.append(
                        Container(name=name, is_running=state == "running", status=status, **about)
                    )
        except ValueError:
            # One odd line says nothing against the others.
            continue
    order = ("system", "store", "apt", "brew", "cask")
    updates.sort(key=lambda each: (not each.is_security, order.index(each.source), each.name))
    return {
        "needs_restart": False,
        "graphics": None,
        "battery": None,
        **found,
        "network": Network(**network),
        "tools": tuple(tools),
        "updates": tuple(updates),
        "containers": tuple(containers),
    }


def with_behind(states: tuple[State, ...]) -> tuple[State, ...]:
    """Each with the tools that another machine has in a later version."""
    best: dict[str, str] = {}
    for tool in (tool for state in states for tool in state.tools):
        if _number(tool.version) > _number(best.get(tool.name, "0")):
            best[tool.name] = tool.version
    return tuple(
        state.model_copy(
            update={
                "tools": tuple(
                    tool.model_copy(
                        update={
                            "behind": "" if best[tool.name] == tool.version else best[tool.name]
                        }
                    )
                    for tool in state.tools
                )
            }
        )
        for state in states
    )


def _number(version: str) -> tuple[int, ...]:
    return tuple(int(part) for part in version.split(".") if part.isdecimal())


@cache
def _shared() -> tuple[str, ...]:
    """One connection for all commands on a machine: signing in takes longer than most of them.

    Its socket lies in a folder of our own, and it ends a few minutes after the last command.
    """
    folder = Path(tempfile.mkdtemp(prefix="touchstone-", dir="/tmp"))
    atexit.register(shutil.rmtree, folder, ignore_errors=True)
    return ("-oControlMaster=auto", f"-oControlPath={folder}/%C", "-oControlPersist=300")
