"""What was known when the service stopped, so that after a restart it does not begin with nothing.

Everything in it can be asked for again. So a file that is missing, damaged or of an older version
costs only the wait for the first answers.
"""

import contextlib
import json
import logging
import os
import threading
import time
from pathlib import Path
from typing import Any, Protocol

_log = logging.getLogger(__name__)

#: Seconds between two looks at whether something has to be written.
_APART = 20


class Remembering(Protocol):
    def remember(self) -> Any:
        """What is known, as JSON takes it."""

    def restore(self, told: Any) -> None:
        """Begin with that, and ask again for all of it when somebody looks."""


class Lately:
    """One file for each of those who remember something, readable by the owner alone."""

    def __init__(self, folder: Path) -> None:
        self._folder = folder
        self._members: dict[str, Remembering] = {}
        self._written: dict[str, str] = {}
        self._lock = threading.Lock()

    def add(self, name: str, member: Remembering) -> None:
        self._members[name] = member
        try:
            text = self._path(name).read_text(encoding="utf-8")
            member.restore(json.loads(text))
            self._written[name] = text
        except FileNotFoundError:
            pass
        except Exception as error:
            # Of another version, or damaged: it is asked for anew.
            _log.warning("%s is not remembered: %s", name, type(error).__name__)

    def begin(self) -> None:
        threading.Thread(target=self._keep_writing, daemon=True, name="lately").start()

    def write(self) -> None:
        with self._lock:
            for name, member in self._members.items():
                try:
                    text = json.dumps(member.remember(), ensure_ascii=False)
                except (TypeError, ValueError, RuntimeError) as error:
                    # It changed while it was told. The next time it may not.
                    _log.warning("%s is not written: %s", name, error)
                    continue
                if text != self._written.get(name):
                    self._put(self._path(name), text)
                    self._written[name] = text

    def _path(self, name: str) -> Path:
        return self._folder / f"{name}.json"

    def _put(self, path: Path, text: str) -> None:
        self._folder.mkdir(parents=True, exist_ok=True, mode=0o700)
        new = path.with_suffix(".new")
        with open(os.open(new, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as file:
            file.write(text)
        new.replace(path)

    def _keep_writing(self) -> None:
        while True:
            time.sleep(_APART)
            with contextlib.suppress(OSError):
                self.write()
