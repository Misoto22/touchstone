"""Pictures made by Google's `agy` program (Antigravity), which are part of its subscription.

It puts them into a folder of its own and only says so. So what is new there afterwards is taken.
"""

import shutil
import tempfile
import threading
import time
from pathlib import Path
from typing import Any

from touchstone.command import environment, follow
from touchstone.config import ConfigError
from touchstone.studios import sizes
from touchstone.studios.cloud import Cloud, Stopped
from touchstone.studios.kinds import File, Model, Price, Shape, Wish, Work
from touchstone.studios.shelf import Shelf

_BRAIN = Path(".gemini/antigravity-cli/brain")
_PATIENCE = 300
_ENDS = (".png", ".jpg", ".jpeg", ".webp")
_SHAPES: tuple[Shape, ...] = ("1:1", "3:2", "2:3", "16:9", "9:16")
_MODEL = "nano-banana"
_TASK = (
    "Use the image-generator subagent for the picture below. Wait until it is done and the file is "
    "there, and do nothing else.{start}\n\nAspect ratio: {shape}\n\nThe picture:\n{words}\n\n"
    "Answer only with the full path of the file."
)
_BEGIN = "\n\nFirst read {path} with read_file, and give it to the subagent as the picture to edit."


class Antigravity(Cloud):
    provider, name = "antigravity", "Antigravity"
    #: What is new in the folder belongs to the only one that runs.
    at_once = 1

    def __init__(self, shelf: Shelf, program: str = "", home: Path | None = None) -> None:
        self._home = home or Path.home()
        self._program = program or shutil.which("agy") or ""
        if not self._program and (usual := self._home / ".local/bin/agy").exists():
            self._program = str(usual)
        super().__init__(shelf)

    def is_there(self) -> bool:
        return bool(self._program)

    def needs_key(self) -> bool:
        return False

    def find_models(self) -> tuple[Model, ...]:
        plan = Price(way="plan")
        name = "Nano Banana"
        return (Model(id=_MODEL, name=name, use="image", edits=True, shapes=_SHAPES, price=plan),)

    def send(self, work: str, wish: Wish, start: File | None) -> dict[str, Any]:
        return {}

    def wait(self, work: Work, kept: dict[str, Any], stop: threading.Event) -> list[File]:
        if kept.get("is_sent"):
            raise ConfigError("the service ended while it was made")
        kept |= {"is_sent": True}
        self.started(work, kept)
        wish = Wish.model_validate(kept["wish"])
        with tempfile.TemporaryDirectory(prefix="touchstone-") as name:
            folder, start = Path(name).resolve(), ""
            if work.edits and (given := self._shelf.whole(self.id, work.id, 99)):
                path = folder / f"start.{given[1].rpartition('/')[2]}"
                path.write_bytes(given[0])
                start = _BEGIN.format(path=path)
            task = _TASK.format(start=start, shape=wish.shape or "as it fits", words=wish.words)
            began = time.time()
            command = [self._program, "-p", task, "--mode", "accept-edits"]
            command += ["--output-format", "stream-json", "--print-timeout", f"{_PATIENCE}s"]
            command += ["--add-dir", str(folder)] if start else []
            result = follow(
                command,
                lambda _: not stop.is_set(),
                cwd=folder,
                timeout=_PATIENCE + 30,
                env=environment(),
            )
        if stop.is_set():
            raise Stopped
        found = self._new(began)
        if not found:
            raise ConfigError(
                "Antigravity took too long" if result.timed_out else "Antigravity made no picture"
            )
        return found[:1]

    def _new(self, since: float) -> list[File]:
        """The last one first, as it may have tried more than once."""
        paths = [
            (each.stat().st_mtime, each)
            for each in (self._home / _BRAIN).rglob("*")
            if each.suffix.lower() in _ENDS and ".system_generated" not in each.parts
        ]
        new = [each.read_bytes() for at, each in sorted(paths, reverse=True) if at >= since]
        return [(data, sizes.kind(data)) for data in new if sizes.kind(data)]
