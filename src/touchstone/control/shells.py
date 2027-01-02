"""What is around the screen of a simulator: the real device, as Xcode draws it.

The drawings belong to Xcode and stay on the machine that has it. `shell/` puts
those of a device together into one picture, once for each kind of device, and
says where in it the screen is. Nobody is kept waiting for that: until it is
done, and for what Xcode draws nothing around, there is no shell.
"""

import hashlib
import json
import logging
import shutil
import threading
from concurrent.futures import ThreadPoolExecutor
from importlib.resources import as_file, files
from pathlib import Path

from touchstone.command import environment, run
from touchstone.config import ConfigError
from touchstone.machine import states_directory
from touchstone.records import Record

_log = logging.getLogger(__name__)
_BUILD, _DRAW = 180, 30
_LIST = ["xcrun", "simctl", "list", "devicetypes", "--json"]


class Shell(Record):
    """Shares are of the picture, from its top left corner."""

    #: What the picture is asked for with.
    model: str
    #: Another drawing of the same device has another one.
    mark: str
    #: Of the picture: how wide for each pixel of its height.
    ratio: float
    x: float
    y: float
    width: float
    height: float
    #: How round the screen is, as a share of its width.
    round: float


class Shells:
    def __init__(self) -> None:
        self._known: dict[str, Shell | None] = {}
        self._asked: set[str] = set()
        self._lock = threading.Lock()
        self._pool = ThreadPoolExecutor(max_workers=1, thread_name_prefix="shells")
        self._place: Path | None = None
        self._bundles: dict[str, str] = {}

    def of(self, type_: str) -> Shell | None:
        """That of a device type of Xcode, or nothing yet."""
        with self._lock:
            if type_ and type_ not in self._asked:
                self._asked.add(type_)
                self._pool.submit(self._learn, type_)
            return self._known.get(type_)

    def picture(self, model: str) -> bytes:
        known = next((each for each in self._known.values() if each and each.model == model), None)
        if known is None or self._place is None:
            raise ConfigError("nothing is drawn around this simulator")
        return (self._place / f"{model}.png").read_bytes()

    def _learn(self, type_: str) -> None:
        try:
            found = self._draw(type_)
        except ConfigError, OSError, ValueError:
            _log.exception("the shell of %s could not be drawn", type_)
            found = None
        with self._lock:
            self._known[type_] = found

    def _draw(self, type_: str) -> Shell | None:
        if self._place is None:
            self._place = _built()
        if not self._bundles:
            listed = run(_LIST, cwd=Path.home(), timeout=60, env=environment("DEVELOPER_DIR"))
            if not listed.ok:
                raise ConfigError("Xcode does not say which devices there are")
            for each in json.loads(listed.stdout)["devicetypes"]:
                self._bundles[each["identifier"]] = each["bundlePath"]
        bundle = self._bundles.get(type_)
        if bundle is None:
            return None
        # A name that nobody else chose cannot lead anywhere.
        model = hashlib.sha256(type_.encode()).hexdigest()[:16]
        picture, told = self._place / f"{model}.png", self._place / f"{model}.json"
        if not (picture.exists() and told.exists()):
            drawn = run(
                [str(self._place / "shell"), bundle, str(picture)], cwd=self._place, timeout=_DRAW
            )
            if not drawn.ok:
                return None
            told.write_text(drawn.stdout)
        where = json.loads(told.read_text())
        mark = hashlib.sha256(picture.read_bytes()).hexdigest()[:12]
        return Shell(model=model, mark=mark, **where)


def _built() -> Path:
    """What draws them, once for each version of it and of Xcode. Beside it is what it drew."""
    with as_file(files(__package__).joinpath("shell/main.swift")) as source:
        xcode = run(["xcodebuild", "-version"], cwd=Path.home(), timeout=60)
        if not xcode.ok:
            raise ConfigError("Xcode is not installed on this machine")
        root = states_directory() / "shells"
        about = source.read_bytes() + xcode.stdout.encode()
        place = root / hashlib.sha256(about).hexdigest()[:12]
        if (place / "shell").exists():
            return place
        shutil.rmtree(root, ignore_errors=True)
        place.mkdir(parents=True)
        made = run(
            [
                *("xcrun", "swiftc", "-O", "-swift-version", "6"),
                *(str(source), "-o", str(place / "new")),
            ],
            cwd=place,
            timeout=_BUILD,
            env=environment("DEVELOPER_DIR"),
        )
        if not made.ok:
            print(made.tail(2000), flush=True)
            raise ConfigError("what draws the shells could not be built with this Xcode")
        (place / "new").rename(place / "shell")
        return place
