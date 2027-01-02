"""A terminal on one of the machines, for its owner who is somewhere else.

Where that machine has `tmux`, the terminal goes on there when the line breaks, and the next one
finds it as it was left.
"""

import asyncio
import contextlib
import ctypes
import fcntl
import json
import os
import pty
import signal
import struct
import subprocess
import termios
from pathlib import Path
from typing import Annotated

from pydantic import Field, ValidationError
from starlette.websockets import WebSocket, WebSocketDisconnect

from touchstone.command import environment
from touchstone.records import Record

#: Bytes read at once, and those that may come at once.
_PIECE, _MOST = 1 << 16, 1 << 20
#: The name of it in `tmux`, which is not one that somebody at the machine would take.
_NAME = "touchstone"
#: Without the line of `tmux` at the foot, which takes room, and with its own way to scroll.
_BEGIN = f"""
if command -v tmux >/dev/null 2>&1; then
  exec tmux new-session -A -D -s {_NAME} \\; set status off \\; set mouse on
fi
exec "${{SHELL:-/bin/sh}}" -l
"""
#: In the login shell of the account there, since that one knows where its programs are.
COMMAND = f"exec \"${{SHELL:-/bin/sh}}\" -lc '{_BEGIN}'"


class Size(Record):
    columns: Annotated[int, Field(ge=10, le=500)] = 80
    rows: Annotated[int, Field(ge=4, le=300)] = 24


async def serve(line: WebSocket, argv: list[str], size: Size) -> None:
    """Bytes go both ways as they are. A text says how large the terminal is now."""
    await line.accept()
    ours, theirs = pty.openpty()
    _fit(ours, size)
    env = environment("SSH_AUTH_SOCK") | {"TERM": "xterm-256color", "COLORTERM": "truecolor"}
    env.setdefault("LANG", "en_US.UTF-8")
    try:
        process = subprocess.Popen(
            argv,
            cwd=Path.home(),
            env=env,
            stdin=theirs,
            stdout=theirs,
            stderr=theirs,
            start_new_session=True,
            preexec_fn=_own_terminal,
        )
    except OSError:
        os.close(ours)
        await _close(line, {"ended": 127})
        return
    finally:
        os.close(theirs)

    async def tell() -> None:
        while piece := await asyncio.to_thread(_read, ours):
            await line.send_bytes(piece)

    async def hear() -> None:
        while (came := await line.receive())["type"] != "websocket.disconnect":
            if typed := came.get("bytes"):
                if len(typed) > _MOST:
                    return
                await asyncio.to_thread(_write, ours, typed)
            elif text := came.get("text"):
                with contextlib.suppress(ValidationError):
                    _fit(ours, Size.model_validate_json(text))

    telling, hearing = asyncio.create_task(tell()), asyncio.create_task(hear())
    try:
        await asyncio.wait({telling, hearing}, return_when=asyncio.FIRST_COMPLETED)
    finally:
        # Hung up, as when a window is closed. What `tmux` holds goes on.
        with contextlib.suppress(ProcessLookupError, PermissionError):
            os.killpg(process.pid, signal.SIGHUP)
        # Begun at once, so that the program is seen to its end even if this is cancelled meanwhile.
        ending = asyncio.get_running_loop().run_in_executor(None, _end, process)
        try:
            code = await asyncio.shield(ending)
            hearing.cancel()
            # Nothing holds the other end any more, so that this one has come to its end too.
            await settle({telling, hearing})
        finally:
            os.close(ours)
        await _close(line, {"ended": code})


async def settle(ways: set[asyncio.Task[None]]) -> None:
    """Wait for both ways of a line to end. That the other side has hung up is no fault."""
    await asyncio.wait(ways)
    for way in ways:
        fault = None if way.cancelled() else way.exception()
        if fault and not isinstance(fault, (WebSocketDisconnect, OSError, EOFError, RuntimeError)):
            raise fault


async def _close(line: WebSocket, told: dict[str, int]) -> None:
    with contextlib.suppress(RuntimeError, WebSocketDisconnect):
        await line.send_text(json.dumps(told))
        await line.close()


#: The one of C, since Python sets signals in its main thread only.
_signal = ctypes.CDLL(None).signal
_signal.argtypes, _signal.restype = (ctypes.c_int, ctypes.c_void_p), ctypes.c_void_p


def _own_terminal() -> None:
    # A service begun in the background was told to ignore these. What it starts would inherit
    # that, and no key could stop anything.
    for each in (signal.SIGINT, signal.SIGQUIT, signal.SIGHUP, signal.SIGTERM, signal.SIGTSTP):
        _signal(each, None)
    fcntl.ioctl(0, termios.TIOCSCTTY, 0)


def _fit(terminal: int, size: Size) -> None:
    fcntl.ioctl(terminal, termios.TIOCSWINSZ, struct.pack("HHHH", size.rows, size.columns, 0, 0))


def _read(terminal: int) -> bytes:
    try:
        return os.read(terminal, _PIECE)
    except OSError:
        return b""  # Linux says so when the program has ended.


def _write(terminal: int, typed: bytes) -> None:
    with contextlib.suppress(OSError):
        while typed:
            typed = typed[os.write(terminal, typed) :]


def _end(process: subprocess.Popen[bytes]) -> int:
    try:
        return process.wait(timeout=3)
    except subprocess.TimeoutExpired:
        with contextlib.suppress(ProcessLookupError, PermissionError):
            os.killpg(process.pid, signal.SIGKILL)
        return process.wait()
