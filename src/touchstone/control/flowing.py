"""The line on which a session is read while it works."""

import asyncio
import contextlib
import json
import os
import signal
from collections.abc import Callable
from typing import Any

from starlette.concurrency import run_in_threadpool
from starlette.websockets import WebSocket, WebSocketDisconnect

from touchstone.command import environment

#: Bytes of one thing that is told: a whole answer, where somebody begins to read late.
_LONGEST = 2**23


async def flow(
    line: WebSocket,
    argv: list[str],
    script: str,
    dressed: Callable[[dict[str, Any]], dict[str, Any]],
) -> None:
    """Pass on what a program on the machine of the session says, for as long as somebody reads."""
    await line.accept()
    process = await asyncio.create_subprocess_exec(
        *argv, stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE,
        stderr=asyncio.subprocess.DEVNULL, env=environment("SSH_AUTH_SOCK"),
        start_new_session=True, limit=_LONGEST,
    )  # fmt: skip
    assert process.stdin and process.stdout
    gone = asyncio.create_task(_gone(line))
    try:
        process.stdin.write(script.encode())
        process.stdin.close()
        told = aiter(process.stdout)
        while True:
            came = asyncio.ensure_future(anext(told, b""))
            await asyncio.wait((came, gone), return_when=asyncio.FIRST_COMPLETED)
            if gone.done() or not (said := await came):
                came.cancel()
                break
            if said.strip():
                if (told_ := json.loads(said)).get("items") is not None:
                    said = json.dumps(await run_in_threadpool(dressed, told_)).encode()
                await line.send_text(said.decode().rstrip("\n"))
    finally:
        gone.cancel()
        with contextlib.suppress(ProcessLookupError):
            os.killpg(process.pid, signal.SIGKILL)
        await process.wait()
        with contextlib.suppress(RuntimeError, WebSocketDisconnect):
            await line.close()


async def _gone(line: WebSocket) -> None:
    while (await line.receive())["type"] != "websocket.disconnect":
        pass
