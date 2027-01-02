"""Ways to a port that only another machine itself can reach, open while somebody uses them."""

import socket
import subprocess
import threading
import time
from collections.abc import Callable
from urllib.parse import urlsplit

from touchstone.command import environment

#: Seconds after which one that nobody uses is closed, and that one may take to open.
_IDLE, _PATIENCE = 300, 12


class Bridge:
    def __init__(self, argv: Callable[[int], list[str]]) -> None:
        """`argv` is what runs, given the port that it should answer at here."""
        self._argv = argv
        self._process: subprocess.Popen[bytes] | None = None
        self._port, self._used = 0, 0.0
        self._lock = threading.Lock()

    def port(self) -> int:
        """Where it answers on this machine. Raises `OSError`."""
        with self._lock:
            self._used = time.monotonic()
            if self._process and self._process.poll() is None:
                return self._port
            self._port = _free()
            self._process = subprocess.Popen(
                self._argv(self._port),
                stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                env=environment("SSH_AUTH_SOCK"),
            )
            try:
                self._wait(self._process)
            except OSError:
                self._process.kill()
                self._process.wait()
                raise
            threading.Thread(target=self._watch, args=(self._process,), daemon=True).start()
            return self._port

    def _wait(self, process: subprocess.Popen[bytes]) -> None:
        until = time.monotonic() + _PATIENCE
        while time.monotonic() < until:
            if process.poll() is not None:
                break
            try:
                socket.create_connection(("127.0.0.1", self._port), timeout=1).close()
                return
            except OSError:
                time.sleep(0.1)
        raise OSError("the machine does not answer")

    def _watch(self, process: subprocess.Popen[bytes]) -> None:
        while process.poll() is None:
            if time.monotonic() - self._used > _IDLE:
                process.terminate()
                process.wait()
                return
            time.sleep(10)


def is_own(url: str) -> bool:
    """Whether an address is meant as the machine itself says it."""
    return urlsplit(url).hostname in ("127.0.0.1", "localhost", "::1")


def _free() -> int:
    with socket.socket() as found:
        found.bind(("127.0.0.1", 0))
        return found.getsockname()[1]
