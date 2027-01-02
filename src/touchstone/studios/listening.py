"""What ComfyUI says by itself while it draws: that its queue changed, how far it is, how it looks.

It is listened to only while somebody looks, or a picture of ours is being made. Without it nothing
is missing but the progress, as the queue is asked for as well.
"""

import json
import logging
import struct
import threading
import time
from collections.abc import Callable, Iterable
from typing import Any

from websockets.exceptions import WebSocketException
from websockets.sync.client import connect

_log = logging.getLogger(__name__)
#: Seconds after which it is no longer listened to, and between two tries.
_LONG, _APART = 60, 5
#: What a picture of how far it is begins with: one of the running work, or one that says of which.
_BARE, _NAMED = 1, 4
_KINDS = {1: "image/jpeg", 2: "image/png"}
#: Bytes of one message at most.
_LARGEST = 40_000_000


class Listener:
    def __init__(
        self,
        address: Callable[[], str],
        client: str,
        *,
        changed: Callable[[], None],
        moved: Callable[[str, float], None],
        looks: Callable[[str, bytes, str], None],
    ) -> None:
        """`moved` gets how far a work is, and `looks` a picture of it, for an empty name the one
        that runs."""
        self._address, self._client = address, client
        self._changed, self._moved, self._looks = changed, moved, looks
        self._until = 0.0
        self._lock = threading.Lock()
        self._is_on = False
        #: Whether it hears everything that changes there.
        self.hears = False

    def wake(self) -> None:
        with self._lock:
            self._until = time.monotonic() + _LONG
            if self._is_on:
                return
            self._is_on = True
        threading.Thread(target=self._stay, daemon=True, name="comfy").start()

    def _stay(self) -> None:
        while True:
            try:
                self._listen()
            except OSError, WebSocketException, ValueError:
                self.hears = False
                time.sleep(_APART)
            self.hears = False
            with self._lock:
                if time.monotonic() > self._until:
                    self._is_on = False
                    return

    def _listen(self) -> None:
        address = self._address().replace("http", "ws", 1)
        with connect(
            f"{address}/ws?clientId={self._client}", open_timeout=8, max_size=_LARGEST
        ) as line:
            # Then it says of which work a picture is. Older ones do not know the question.
            told = {"type": "feature_flags", "data": {"supports_preview_metadata": True}}
            line.send(json.dumps(told))
            self.hears = True
            self._changed()
            while time.monotonic() < self._until:
                try:
                    said = line.recv(timeout=5)
                except TimeoutError:
                    continue
                try:
                    self._hear(said)
                except ValueError, KeyError, TypeError, struct.error, AttributeError:
                    _log.debug("ComfyUI said something that is not known here")

    def _hear(self, said: str | bytes) -> None:
        if isinstance(said, bytes):
            self._see(said)
            return
        told = json.loads(said)
        kind, data = told["type"], told.get("data") or {}
        if kind in ("status", "execution_success", "execution_error", "execution_interrupted"):
            self._changed()
        elif kind == "progress_state":
            share = _share(data["nodes"].values())
            if share is not None:
                self._moved(data["prompt_id"], share)
        elif kind == "progress" and data.get("max"):
            self._moved(data.get("prompt_id") or "", data["value"] / data["max"])

    def _see(self, said: bytes) -> None:
        kind, form = struct.unpack(">II", said[:8])
        if kind == _BARE:
            self._looks("", said[8:], _KINDS.get(form, "image/jpeg"))
        elif kind == _NAMED:
            about = json.loads(said[8 : 8 + form])
            self._looks(about["prompt_id"], said[8 + form :], about.get("image_type", "image/jpeg"))


def _share(nodes: Iterable[dict[str, Any]]) -> float | None:
    """How far the step is that takes many steps, which is the drawing itself."""
    long = [each for each in nodes if (each.get("max") or 0) > 1]
    if not long:
        return None
    return min(sum(each["value"] for each in long) / sum(each["max"] for each in long), 1)
