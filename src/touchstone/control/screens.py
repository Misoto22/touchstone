"""The screens of the owner's Macs while they are somewhere else, with the pointer and the keys.

A small app on that Mac does it, built here from `screen/`. macOS asks the owner at the Mac whether
it may see the screen and move the pointer; nothing here can answer that for them.
"""

import asyncio
import base64
import contextlib
import hashlib
import io
import json
import platform
import plistlib
import re
import secrets
import shlex
import shutil
import tarfile
import threading
from collections.abc import Callable
from importlib.resources import as_file, files
from pathlib import Path
from typing import Annotated, Any, Literal

from pydantic import Field, ValidationError
from starlette.websockets import WebSocket, WebSocketDisconnect

from touchstone.command import environment, run
from touchstone.config import ConfigError
from touchstone.control.machines import Machines
from touchstone.control.terminals import settle
from touchstone.machine import states_directory
from touchstone.records import Record

#: Seconds for it to start, to be built and to be brought to another Mac.
_START, _BUILD, _BRING = 15, 180, 60
#: Bytes in one piece at most. A whole picture of a large screen has less.
_MOST = 1 << 24
_APP = "Touchstone Screen.app"
#: Where it lies on another Mac, seen from the home folder there.
_THERE = ".local/state/touchstone/screen"
#: The oldest macOS that it runs on, as its Info.plist has it.
_SINCE = "arm64-apple-macos15"
#: What the app opens with a tap, and nothing else by its identifier.
APPS = {"chrome": "com.google.Chrome", "chatgpt": "com.openai.codex", "finder": "com.apple.finder"}
_WHY = {
    "sees": "macOS does not let Touchstone Screen record the screen yet",
    "touches": "macOS does not let Touchstone Screen control the Mac yet",
    "locked": "the Mac is locked",
    "film": "the Mac stopped showing its screen",
}

Share = Annotated[float, Field(ge=0, le=1)]
Far = Annotated[float, Field(ge=-2, le=2)]
Fast = Annotated[float, Field(ge=-40, le=40)]
Key = Literal["command", "control", "option", "shift"]


class ScreenError(ConfigError):
    """Why there is nothing to see. The app knows what helps by the code."""

    def __init__(self, code: int, problem: str) -> None:
        super().__init__(problem)
        self.code = code


class ScreenWish(Record):
    """What the app sends. Which fields matter depends on the action."""

    act: Literal[
        "watch", "seen", "ask", "open", "click", "down", "move", "up", "scroll", "type", "press"
    ]
    screen: Annotated[int, Field(ge=0, lt=2**32)] | None = None
    width: Annotated[int, Field(ge=200, le=3840)] = 1600
    #: The picture that was seen last.
    number: Annotated[int, Field(ge=0, lt=2**32)] = 0
    #: Shares of the screen from its top left corner.
    at: tuple[Share, Share] = (0.5, 0.5)
    side: Literal["left", "right"] = "left"
    count: Annotated[int, Field(ge=1, le=3)] = 1
    by: tuple[Far, Far] = (0, 0)
    #: As a finger scrolls. Without it, it is a turn of the wheel.
    phase: Literal["began", "changed", "ended"] | None = None
    #: Screens in a second when the finger left, after which it rolls on.
    speed: tuple[Fast, Fast] | None = None
    text: str = Field(default="", max_length=4000)
    button: str = Field(default="", max_length=20)
    with_: tuple[Key, ...] = Field(default=(), alias="with", max_length=4)
    app: Literal["", "chrome", "chatgpt", "finder"] = ""


class Door:
    """An open way to the small app on one Mac."""

    def __init__(
        self,
        reader: asyncio.StreamReader,
        writer: asyncio.StreamWriter,
        through: asyncio.subprocess.Process | None = None,
    ) -> None:
        self._reader, self._writer, self._through = reader, writer, through

    async def tell(self, wish: dict[str, Any]) -> None:
        self._writer.write(json.dumps(wish).encode() + b"\n")
        await self._writer.drain()

    async def piece(self) -> bytes:
        size = int.from_bytes(await self._reader.readexactly(4))
        if not 0 < size <= _MOST:
            raise ConnectionError
        return await self._reader.readexactly(size)

    async def close(self) -> None:
        self._writer.close()
        if self._through is not None:
            with contextlib.suppress(ProcessLookupError):
                self._through.kill()
            await self._through.wait()


class Screens:
    def __init__(self, machines: Machines) -> None:
        self._machines = machines
        self._meetings: dict[str, tuple[int, str]] = {}
        self._locks: dict[str, asyncio.Lock] = {}

    async def show(self, line: WebSocket, machine: str, note: Callable[[str, str], None]) -> None:
        """What is on the screen goes out as it comes, and what is wished goes in.

        Bytes are pieces of the film. A text says how the screen is, or why something was not done.
        """
        await line.accept()
        try:
            door, first = await self._open(machine)
        except ConfigError as error:
            with contextlib.suppress(RuntimeError, WebSocketDisconnect):
                code = error.code if isinstance(error, ScreenError) else 200
                await line.send_text(json.dumps({"problem": str(error), "code": code}))
                await line.close()
            return
        note("screen opened", machine)

        async def out() -> None:
            piece = first
            while True:
                match piece[:1]:
                    case b"s":
                        await line.send_text(json.dumps(_state(piece[1:])))
                    case b"-":
                        why = piece[1:].decode(errors="replace")
                        told = {"refused": why, "problem": _WHY.get(why, "the Mac did not do that")}
                        await line.send_text(json.dumps(told))
                    case _:
                        await line.send_bytes(piece)
                piece = await door.piece()

        async def into() -> None:
            while (came := await line.receive())["type"] != "websocket.disconnect":
                try:
                    wish = ScreenWish.model_validate_json(came.get("text") or "")
                except ValidationError:
                    continue
                given = wish.model_dump(by_alias=True)
                if wish.act == "open":
                    if not wish.app:
                        continue
                    given["app"] = APPS[wish.app]
                    note("screen: app opened", f"{machine} {wish.app}")
                await door.tell(given)

        ways = {asyncio.create_task(out()), asyncio.create_task(into())}
        try:
            await asyncio.wait(ways, return_when=asyncio.FIRST_COMPLETED)
        finally:
            for way in ways:
                way.cancel()
            await settle(ways)
            await door.close()
            with contextlib.suppress(RuntimeError, WebSocketDisconnect):
                await line.close()

    async def _open(self, machine: str) -> tuple[Door, bytes]:
        """A way to it, and the first that it said. It is started where it does not run."""
        async with self._locks.setdefault(machine, asyncio.Lock()):
            meeting = self._meetings.get(machine)
            if meeting and (found := await self._knock(machine, meeting)):
                return found
            meeting = await asyncio.to_thread(self._begin, machine)
            until = asyncio.get_running_loop().time() + _START
            while asyncio.get_running_loop().time() < until:
                if found := await self._knock(machine, meeting):
                    self._meetings[machine] = meeting
                    return found
                await asyncio.sleep(0.2)
        raise ScreenError(
            201, "what shows the screen did not start; somebody has to be signed in there"
        )

    async def _knock(self, machine: str, meeting: tuple[int, str]) -> tuple[Door, bytes] | None:
        port, key = meeting
        door = None
        try:
            if self._machines.is_here(machine):
                door = Door(*await asyncio.open_connection("127.0.0.1", port))
            else:
                through = await asyncio.create_subprocess_exec(
                    *self._machines.through(machine, port),
                    stdin=asyncio.subprocess.PIPE,
                    stdout=asyncio.subprocess.PIPE,
                    stderr=asyncio.subprocess.DEVNULL,
                    env=environment("SSH_AUTH_SOCK"),
                )
                assert through.stdout is not None and through.stdin is not None
                door = Door(through.stdout, through.stdin, through)
            await door.tell({"key": key, "act": "state"})
            return door, await asyncio.wait_for(door.piece(), 10)
        except OSError, EOFError, TimeoutError:
            if door is not None:
                await door.close()
            return None

    def _begin(self, machine: str) -> tuple[int, str]:
        app = _built()
        version = app.parent.name
        # One that programs take for a moment. Another one there is seen by its key, and then again.
        port, key = 49152 + secrets.randbelow(16000), secrets.token_hex(16)
        note = json.dumps({"port": port, "key": key})
        if self._machines.is_here(machine):
            root = app.parent.parent
        else:
            root = Path(_THERE)
            self._bring(machine, app)
        # The key goes in through the standard input. Arguments are seen by everybody there.
        # Through `open` it is an app of its own to macOS, which then asks for it and not for us.
        script = f"""cd; umask 077; cd {shlex.quote(str(root))} || exit 1
note="$PWD/{secrets.token_hex(8)}.json"; cat > "$note"
open -n -g "$PWD/{version}/{_APP}" --args "$note" || rm -f "$note"
"""
        self._do(machine, script, note, _START)
        return port, key

    def _bring(self, machine: str, app: Path) -> None:
        """To another Mac, once for each version of it."""
        version = app.parent.name
        look = f'cd; [ "$(uname)" = Darwin ] && echo mac; [ -d "{_THERE}/{version}" ] && echo there'
        found = self._do(machine, look, "", _START).split()
        if "mac" not in found:
            raise ScreenError(202, "only the screen of a Mac can be shown")
        if "there" in found:
            return
        packed = io.BytesIO()
        with tarfile.open(fileobj=packed, mode="w:gz") as tar:
            tar.add(app, arcname=f"new/{_APP}")
        script = f"""cd; umask 077; mkdir -p "{_THERE}" && cd "{_THERE}" || exit 1
rm -rf new; base64 -D | tar xzf - || exit 1
find . -mindepth 1 -maxdepth 1 -type d ! -name new -exec rm -rf {{}} +
mv new {version} && echo there
"""
        sent = base64.b64encode(packed.getvalue()).decode()
        if "there" not in self._do(machine, script, sent, _BRING).split():
            raise ScreenError(203, "what shows the screen could not be brought there")

    def _do(self, machine: str, script: str, stdin: str, timeout: float) -> str:
        shell, env = self._machines.shells()[machine], environment("SSH_AUTH_SOCK")
        # Not every `ssh` hands the code back, so what was printed has to say how it went.
        return run(shell(script), cwd=Path.home(), timeout=timeout, env=env, stdin=stdin).stdout


def _state(told: bytes) -> dict[str, Any]:
    state = json.loads(told)
    return {
        "sees": state["sees"],
        "touches": state["touches"],
        "is_locked": state["isLocked"],
        "front": state["front"],
        "screens": state["screens"],
    }


_building = threading.Lock()


def _signer() -> str:
    """The owner's own certificate for apps, if there is one.

    What the owner allows is bound to who signed it. Without a certificate it is bound to this very
    build, and every new version has to be allowed again at the Mac.
    """
    command = ["security", "find-identity", "-v", "-p", "codesigning"]
    told = run(command, cwd=Path.home(), timeout=20).stdout
    found = re.search(r"([0-9A-F]{40}) \"Apple Development", told)
    return found[1] if found else "-"


def _built() -> Path:
    """Built once for each version of it."""
    if platform.system() != "Darwin":
        raise ScreenError(202, "only a Mac can show the screen of a Mac")
    root = states_directory() / "screen"
    with _building, as_file(files(__package__).joinpath("screen")) as source:
        signer = _signer()
        about = b"".join(path.read_bytes() for path in sorted(source.iterdir()) if path.is_file())
        about += signer.encode()
        place = root / hashlib.sha256(about).hexdigest()[:12]
        if (place / _APP).exists():
            return place / _APP
        new = root / f"new-{secrets.token_hex(4)}" / _APP
        (new / "Contents/MacOS").mkdir(parents=True)
        shutil.copy(source / "Info.plist", new / "Contents/Info.plist")
        name = plistlib.loads((source / "Info.plist").read_bytes())["CFBundleExecutable"]
        built = run(
            [
                *("xcrun", "swiftc", "-O", "-swift-version", "6", "-target", _SINCE),
                *(str(source / "main.swift"), "-o", str(new / "Contents/MacOS" / name)),
            ],
            cwd=root,
            timeout=_BUILD,
        )
        signed = built.ok and run(["codesign", "-s", signer, str(new)], cwd=root, timeout=60).ok
        if not signed:
            print(built.tail(2000), flush=True)
            shutil.rmtree(new.parent, ignore_errors=True)
            raise ScreenError(204, "what shows the screen could not be built; it needs Xcode")
        for old in root.iterdir():
            if old.is_dir() and old != new.parent:
                shutil.rmtree(old, ignore_errors=True)
        new.parent.rename(place)
        return place / _APP
