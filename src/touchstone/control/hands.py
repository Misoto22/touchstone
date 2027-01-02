"""The program inside a simulator that looks and touches for somebody who is somewhere else.

It is a UI test that never ends, built here from `hands/`. That needs neither a
window of the Simulator nor the permissions of macOS for the screen and the
mouse. It answers on this machine only, and only to who knows its key.
"""

import hashlib
import json
import os
import secrets
import shutil
import signal
import socket
import subprocess
import threading
import time
from contextlib import suppress
from dataclasses import dataclass
from importlib.resources import as_file, files
from pathlib import Path
from typing import Any

from touchstone.command import environment, run
from touchstone.config import ConfigError
from touchstone.machine import states_directory

#: Seconds until it has begun, and without a wish until it is stopped.
_START, _IDLE = 60, 600
_BUILD = 300


@dataclass(slots=True)
class _Open:
    process: subprocess.Popen[bytes]
    port: int
    key: str
    used: float


class Hands:
    def __init__(self) -> None:
        self._open: dict[str, _Open] = {}
        self._locks: dict[str, threading.Lock] = {}
        self._lock = threading.Lock()

    def ask(self, udid: str, platform: str, wish: dict[str, Any]) -> bytes:
        """Carry out a wish, and begin first if need be."""
        with self._lock:
            lock = self._locks.setdefault(udid, threading.Lock())
        with lock:
            open_ = self._open.get(udid)
            if open_ is None or open_.process.poll() is not None:
                open_ = self._open[udid] = self._begin(udid, platform)
            open_.used = time.monotonic()
        try:
            return _send(open_, wish)
        except OSError:
            self.stop(udid)
            raise ConfigError("the simulator does not answer") from None

    def stop(self, udid: str) -> None:
        open_ = self._open.pop(udid, None)
        if open_:
            with suppress(ProcessLookupError, PermissionError):
                os.killpg(open_.process.pid, signal.SIGTERM)

    def close(self) -> None:
        for udid in tuple(self._open):
            self.stop(udid)

    def _begin(self, udid: str, platform: str) -> _Open:
        for other, open_ in tuple(self._open.items()):
            if time.monotonic() - open_.used > _IDLE:
                self.stop(other)
        built = self._built(platform)
        with socket.create_server(("127.0.0.1", 0)) as taken:
            port = taken.getsockname()[1]
        key = secrets.token_hex(16)
        process = subprocess.Popen(
            [
                *("xcodebuild", "test-without-building", "-xctestrun", str(built)),
                *("-destination", f"id={udid}", "-resultBundlePath"),
                str(built.parent / f"result-{secrets.token_hex(6)}"),
            ],
            env=environment("DEVELOPER_DIR")
            | {"TEST_RUNNER_HANDS_PORT": str(port), "TEST_RUNNER_HANDS_KEY": key},
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            start_new_session=True,
        )
        open_ = _Open(process, port, key, time.monotonic())
        until = time.monotonic() + _START
        while time.monotonic() < until and process.poll() is None:
            with suppress(OSError):
                if _send(open_, {"act": "look", "width": 10}):
                    threading.Thread(target=self._watch, args=(udid, open_), daemon=True).start()
                    return open_
            time.sleep(0.3)
        with suppress(ProcessLookupError, PermissionError):
            os.killpg(process.pid, signal.SIGTERM)
        raise ConfigError("the simulator could not be reached; look whether it has started")

    def _watch(self, udid: str, open_: _Open) -> None:
        """End it once nobody has looked for a while."""
        while self._open.get(udid) is open_ and open_.process.poll() is None:
            if time.monotonic() - open_.used > _IDLE:
                self.stop(udid)
            time.sleep(15)

    def _built(self, platform: str) -> Path:
        """The test for a platform, built once for each version of it and of Xcode."""
        with self._lock, as_file(files(__package__).joinpath("hands")) as source:
            here = Path.home()
            xcode = run(["xcodebuild", "-version"], cwd=here, timeout=60)
            if not xcode.ok:
                raise ConfigError("Xcode is not installed on this machine")
            parts = [path for path in sorted(source.rglob("*")) if path.is_file()]
            about = b"".join(path.read_bytes() for path in parts) + xcode.stdout.encode()
            root = states_directory() / "hands"
            place = root / f"{platform}-{hashlib.sha256(about).hexdigest()[:12]}"
            if not (place / "done").exists():
                for old in root.glob(f"{platform}-*"):
                    shutil.rmtree(old, ignore_errors=True)
                shutil.copytree(source, place / "source")
                _make(place, platform)
                (place / "done").touch()
            found = sorted((place / "data/Build/Products").glob("*.xctestrun"))
            if not found:
                raise ConfigError("Xcode built nothing that could look at a simulator")
            return found[0]


def _make(place: Path, platform: str) -> None:
    source = place / "source"
    if not run(["xcodegen", "generate", "--quiet"], cwd=source, timeout=60).ok:
        raise ConfigError("xcodegen is missing; install it with `brew install xcodegen`")
    command = [
        *("xcodebuild", "build-for-testing", "-quiet", "-scheme", "Hands"),
        *("-destination", f"generic/platform={platform} Simulator"),
        *("-derivedDataPath", str(place / "data")),
    ]
    if not (made := run(command, cwd=source, timeout=_BUILD)).ok:
        print(made.tail(2000), flush=True)
        raise ConfigError("what looks at a simulator could not be built with this Xcode")


def _send(open_: _Open, wish: dict[str, Any]) -> bytes:
    with socket.create_connection(("127.0.0.1", open_.port), timeout=20) as connection:
        connection.sendall(json.dumps({"key": open_.key} | wish).encode() + b"\n")
        found = b""
        while part := connection.recv(1 << 16):
            found += part
    return found
