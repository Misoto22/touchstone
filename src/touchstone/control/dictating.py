"""The line on which the app sends speech while it is spoken, and gets its words back."""

import asyncio
import json
from collections.abc import Callable, Iterable

from starlette.concurrency import run_in_threadpool
from starlette.websockets import WebSocket, WebSocketDisconnect

from touchstone.config import ConfigError
from touchstone.control.hearing import RATE, Dictation, Ear

#: Seconds of new speech that are worth a look, and bytes that may come at once.
_ENOUGH, _PIECE = 0.25, RATE * 2 * 5


async def dictate(line: WebSocket, ear: Ear, names: Callable[[], Iterable[str]]) -> None:
    """Sound comes as bytes. `pause` settles what was said, and `end` is the last of it."""
    await line.accept()
    known = tuple(names())
    said = Dictation(lambda sound: ear.hear(sound, known))
    waits = asyncio.Event()
    asked: list[str] = []

    async def listen() -> None:
        try:
            while "end" not in asked:
                came = await line.receive()
                if came["type"] == "websocket.disconnect":
                    raise WebSocketDisconnect
                if sound := came.get("bytes"):
                    if len(sound) > _PIECE:
                        raise WebSocketDisconnect
                    said.add(sound)
                elif (word := came.get("text")) in ("pause", "end"):
                    asked.append(word)
                waits.set()
        except WebSocketDisconnect:
            asked.append("gone")
            waits.set()

    async def tell(**more: bool) -> None:
        await line.send_text(json.dumps({"settled": said.settled, "live": said.live} | more))

    listener = asyncio.create_task(listen())
    try:
        await run_in_threadpool(ear.wake)
        await tell(is_ready=True)
        while "gone" not in asked:
            await waits.wait()
            waits.clear()
            if "gone" in asked:
                break
            if asked:
                is_last = "end" in asked
                asked.clear()
                await run_in_threadpool(said.end)
                await tell(is_settled=True)
                if is_last:
                    await line.close()
                    break
            elif said.unheard >= _ENOUGH:
                await run_in_threadpool(said.look)
                await tell()
    except ConfigError as error:
        await line.send_text(json.dumps({"problem": str(error)}))
        await line.close()
    except WebSocketDisconnect, RuntimeError:
        # Whoever spoke has hung up.
        pass
    finally:
        listener.cancel()
