"""Turns speech into words while somebody speaks, with a model on this machine."""

import array
import base64
import json
import re
import subprocess
import threading
import time
from collections.abc import Callable, Iterable
from importlib.resources import files
from pathlib import Path

from touchstone.command import environment
from touchstone.config import ConfigError

#: Samples in a second.
RATE = 16_000
#: Seconds after which a model that nobody speaks to is let go of.
_IDLE = 600
#: Seconds of speech that are heard again and again until their words settle: from then on at the
#: next pause, and at last without one.
_SETTLES, _LONGEST = 6, 20
#: A pause is so many blocks of a fiftieth of a second, each below so much of the loudest.
_BLOCK, _PAUSE, _QUIET = RATE // 50, 15, 0.06
#: Below it there is nobody speaking. Models hear words in silence.
_SILENCE = 90
_OF_WORDS = re.compile(r"[a-zA-Z0-9]")
#: Where the model and its libraries may be, without being told.
_PYTHONS = ("/opt/homebrew/opt/omlx/libexec/bin/python",)
_MODELS = ("models--Qwen--Qwen3-ASR-1.7B", "models--Qwen--Qwen3-ASR-0.6B")


def found() -> tuple[str, str] | None:
    """A Python with `mlx-audio` and a model, where this machine has both already."""
    python = next((each for each in _PYTHONS if Path(each).exists()), None)
    hub = Path.home() / ".cache" / "huggingface" / "hub"
    kept = (path for name in _MODELS for path in (hub / name / "snapshots").glob("*"))
    model = next((path for path in kept if (path / "config.json").exists()), None)
    return (python, str(model)) if python and model else None


class Ear:
    """The model. It is loaded when somebody begins to speak."""

    def __init__(self, python: str, model: str) -> None:
        self._command = [python, "-u", "-c", _program(), str(Path(model).expanduser())]
        self._process: subprocess.Popen[str] | None = None
        self._lock = threading.Lock()
        self._used = 0.0

    def wake(self) -> None:
        with self._lock:
            self._begun()

    def hear(self, sound: bytes, names: Iterable[str] = ()) -> str:
        asked = {"sound": base64.b64encode(sound).decode(), "names": list(names)}
        with self._lock:
            return str(self._say(self._begun(), json.dumps(asked))["text"])

    def close(self) -> None:
        with self._lock:
            self._end()

    def _begun(self) -> subprocess.Popen[str]:
        self._used = time.monotonic()
        if self._process and self._process.poll() is None:
            return self._process
        self._process = subprocess.Popen(
            self._command,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
            env=environment(),
        )
        self._answer(self._process)
        threading.Thread(target=self._rest, daemon=True, name="ear").start()
        return self._process

    def _say(self, process: subprocess.Popen[str], line: str) -> dict[str, object]:
        assert process.stdin
        try:
            process.stdin.write(line + "\n")
            process.stdin.flush()
        except OSError:
            self._end()
            raise ConfigError("the speech model has stopped") from None
        return self._answer(process)

    def _answer(self, process: subprocess.Popen[str]) -> dict[str, object]:
        assert process.stdout
        line = process.stdout.readline()
        if not line:
            self._end()
            raise ConfigError("the speech model does not start; see `dictation` in the README")
        return dict(json.loads(line))

    def _end(self) -> None:
        if self._process:
            self._process.kill()
            self._process.wait()
            self._process = None

    def _rest(self) -> None:
        while True:
            time.sleep(30)
            with self._lock:
                if self._process is None:
                    return
                if time.monotonic() - self._used > _IDLE:
                    self._end()
                    return


class Dictation:
    """What one person says. Words that settled do not change any more."""

    def __init__(self, hear: Callable[[bytes], str]) -> None:
        self._hear = hear
        self._sound = bytearray()
        self._heard = 0
        self.settled, self.live = "", ""

    def add(self, sound: bytes) -> None:
        self._sound += sound

    @property
    def unheard(self) -> float:
        """Seconds that came since the last look."""
        return (len(self._sound) - self._heard) / 2 / RATE

    def look(self) -> None:
        """Hear again what has not settled."""
        sound = bytes(self._sound[: len(self._sound) // 2 * 2])
        self._heard = len(sound)
        cut = _pause(sound)
        if cut:
            self._settle(sound[:cut])
            sound = sound[cut:]
        # It ends every piece as if it were a sentence, and this one goes on.
        self.live = self._words(sound).rstrip("。.")

    def end(self) -> None:
        """Nothing more comes, for now."""
        self._settle(bytes(self._sound[: len(self._sound) // 2 * 2]))
        self.live = ""

    @property
    def text(self) -> str:
        return joined(self.settled, self.live)

    def _settle(self, sound: bytes) -> None:
        self.settled = joined(self.settled, self._words(sound))
        del self._sound[: len(sound)]
        self._heard = len(self._sound)

    def _words(self, sound: bytes) -> str:
        return self._hear(sound) if max(_loudness(sound), default=0) > _SILENCE else ""


def joined(before: str, after: str) -> str:
    """With a space between, where the languages of both sides have one."""
    if not before or not after:
        return before or after
    is_spaced = _OF_WORDS.match(after[0]) and (before[-1].isascii())
    return f"{before}{' ' if is_spaced else ''}{after}"


def _loudness(sound: bytes) -> list[float]:
    samples = array.array("h", sound)
    blocks = (samples[at : at + _BLOCK] for at in range(0, len(samples), _BLOCK))
    return [(sum(each * each for each in block) / len(block)) ** 0.5 for block in blocks]


def _pause(sound: bytes) -> int:
    """Where what was said so far can be cut, in bytes. 0: not yet."""
    if len(sound) / 2 / RATE < _SETTLES:
        return 0
    loud = _loudness(sound)
    sums = [sum(loud[at : at + _PAUSE]) / _PAUSE for at in range(len(loud) - _PAUSE)]
    # Not in the last moment, where a word may just begin, nor before there is much to keep.
    usable = range(len(sums) // 3, len(sums) - _PAUSE)
    at = min(usable, key=sums.__getitem__)
    if sums[at] > _QUIET * max(loud) and len(loud) * _BLOCK / RATE < _LONGEST:
        return 0
    return (at + _PAUSE // 2) * _BLOCK * 2


def _program() -> str:
    return files(__package__).joinpath("hearing_worker.py").read_text(encoding="utf-8")
