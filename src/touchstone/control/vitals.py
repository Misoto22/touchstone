"""How busy each machine is, now and in the last hours."""

import datetime as dt
import re
import threading
import time
from collections import deque
from collections.abc import Callable
from importlib.resources import files
from pathlib import Path

from touchstone.command import environment, run
from touchstone.config import ConfigError
from touchstone.records import Record

#: Seconds between two looks: while somebody watches, otherwise, and after no answer.
_WATCHED, _USUAL, _MISSED = 1, 60, 20
#: The same for the sensors of a Mac, which take several seconds to read.
_FELT, _FELT_USUALLY, _FELT_NOTHING = 5, 300, 3600
#: Seconds after a request in which somebody still watches, and how long one look may take.
_WATCHING, _PATIENCE = 20, 40
#: Looks that are kept, in memory only, and the least seconds between two of them.
_KEPT, _APART = 240, 45


class Process(Record):
    name: str
    #: Of one core, so that it can be more than 1.
    used: float
    memory: float


class Vitals(Record):
    """What is missing here the machine did not say."""

    at: str
    #: Of all cores, from 0 to 1.
    processor: float
    memory: float
    memory_total: float
    swap: float = 0
    disk: float = 0
    disk_total: float = 0
    #: Bytes a second over the network.
    received: float = 0
    sent: float = 0
    battery: float | None = None
    #: `used`, `charging`, `full`, or `held` where it is plugged in and charges no further.
    charge: str = ""
    celsius: float | None = None
    graphics: float | None = None
    graphics_celsius: float | None = None
    watts: float | None = None
    #: How hot a Mac says it is: `nominal`, `fair`, `serious` or `critical`.
    thermal: str = ""
    fans: tuple[int, ...] = ()
    #: Gigabytes a second between memory and chip.
    bandwidth: float | None = None
    processes: tuple[Process, ...] = ()


class Beat(Record):
    """One look of the past, as much of it as a chart shows."""

    at: str
    processor: float
    memory: float
    graphics: float | None = None
    celsius: float | None = None
    received: float = 0
    sent: float = 0


class Pulse(Record):
    problem: str = ""
    now: Vitals | None = None
    past: tuple[Beat, ...] = ()


#: What SiliconScope prints in its line of sensors.
_SENSORS: dict[str, tuple[str, Callable[[str], object]]] = {
    "graphics": (r"GPU +(\d+)% @", lambda text: int(text) / 100),
    "celsius": (r"CPU (\d+)°C", float),
    "thermal": (r"thermal (\w+)", str),
    "fans": (r"fans ([\d/]+)", lambda text: tuple(map(int, text.split("/")))),
    "bandwidth": (r"total (\d+) GB/s", float),
}


def read(text: str) -> Vitals:
    """What `vitals.sh` says."""
    found: dict[str, object] = {"at": dt.datetime.now(dt.UTC).isoformat(timespec="milliseconds")}
    processes = []
    for line in text.splitlines():
        word, *values = line.split("\t")
        try:
            match word, values:
                case (("processor" | "swap" | "celsius"), [value]):
                    found[word] = float(value)
                case "battery", [value, charge]:
                    found |= {"battery": int(value) / 100, "charge": charge}
                case (("memory" | "disk"), [used, total]):
                    found |= {word: float(used), f"{word}_total": float(total)}
                case "traffic", [received, sent]:
                    found |= {"received": float(received), "sent": float(sent)}
                case "graphics", [used, celsius, watts]:
                    found |= {"graphics": float(used) / 100, "graphics_celsius": float(celsius)}
                    found["watts"] = float(watts)
                case "process", [name, used, memory]:
                    processes.append(
                        Process(name=name, used=float(used) / 100, memory=float(memory))
                    )
        except ValueError:
            # One odd line says nothing against the others.
            continue
    return Vitals.model_validate(found | {"processes": tuple(processes)})


def _beat(now: Vitals) -> Beat:
    return Beat(
        **now.model_dump(include={"at", "processor", "graphics", "celsius", "received", "sent"}),
        memory=now.memory / now.memory_total if now.memory_total else 0,
    )


class Watch:
    """Looks at every machine from time to time, and often while somebody watches."""

    def __init__(self, shells: dict[str, Callable[[str], list[str]]]) -> None:
        self._shells = shells
        self._script = files(__package__).joinpath("vitals.sh").read_text(encoding="utf-8")
        self._sensors = files(__package__).joinpath("sensors.sh").read_text(encoding="utf-8")
        self._pulses = {id_: Pulse() for id_ in shells}
        #: What the sensors said last, by machine.
        self._felt: dict[str, dict[str, object]] = {}
        self._past: dict[str, deque[Beat]] = {id_: deque(maxlen=_KEPT) for id_ in shells}
        self._kept: dict[str, float] = {}
        self._asked: dict[str, float] = {}
        self._wake = {id_: threading.Event() for id_ in shells}
        self._wake_feeling = {id_: threading.Event() for id_ in shells}

    def begin(self) -> None:
        for id_ in self._shells:
            threading.Thread(
                target=self._keep_looking, args=(id_,), daemon=True, name=f"vitals {id_}"
            ).start()
            threading.Thread(
                target=self._keep_feeling, args=(id_,), daemon=True, name=f"sensors {id_}"
            ).start()

    def pulse(self, id_: str) -> Pulse:
        if id_ not in self._pulses:
            raise ConfigError("there is no such machine")
        was_watched = self._is_watched(id_)
        self._asked[id_] = time.monotonic()
        if not was_watched:
            self._wake[id_].set()
            self._wake_feeling[id_].set()
        return self._pulses[id_]

    def look(self, id_: str) -> bool:
        """Ask one machine once. Whether it answered."""
        answer = run(
            self._shells[id_](self._script),
            cwd=Path.home(),
            timeout=_PATIENCE,
            env=environment("SSH_AUTH_SOCK"),
        )
        before = self._pulses[id_]
        if not answer.stdout.rstrip().endswith("end"):
            self._pulses[id_] = before.model_copy(update={"problem": "it does not answer"})
            return False
        now = read(answer.stdout).model_copy(update=self._felt.get(id_, {}))
        if time.monotonic() - self._kept.get(id_, float("-inf")) >= _APART:
            self._kept[id_] = time.monotonic()
            self._past[id_].append(_beat(now))
        self._pulses[id_] = Pulse(now=now, past=tuple(self._past[id_]))
        return True

    def feel(self, id_: str) -> bool:
        """Ask the sensors of one machine once. Whether it has any that are read this way."""
        answer = run(
            self._shells[id_](self._sensors),
            cwd=Path.home(),
            timeout=_PATIENCE,
            env=environment("SSH_AUTH_SOCK"),
        )
        found: dict[str, object] = {}
        for name, (pattern, made) in _SENSORS.items():
            if at := re.search(pattern, answer.stdout):
                found[name] = made(at[1])
        self._felt[id_] = found
        return bool(found) or not answer.ok

    def _is_watched(self, id_: str) -> bool:
        return time.monotonic() - self._asked.get(id_, float("-inf")) < _WATCHING

    def _keep_feeling(self, id_: str) -> None:
        while True:
            self._wake_feeling[id_].clear()
            if self.feel(id_):
                self._wake_feeling[id_].wait(_FELT if self._is_watched(id_) else _FELT_USUALLY)
            else:
                time.sleep(_FELT_NOTHING)

    def _keep_looking(self, id_: str) -> None:
        while True:
            self._wake[id_].clear()
            try:
                answered = self.look(id_)
            except ValueError:
                # It said too little to be told. The next look may say more.
                answered = False
            rest = _WATCHED if self._is_watched(id_) else _USUAL
            self._wake[id_].wait(rest if answered else max(rest, _MISSED))
