"""Who may ask the service for something, and in which form."""

import asyncio
import datetime as dt
import hashlib
import json
import re
import threading
import time
from collections import OrderedDict
from collections.abc import Awaitable, Callable
from dataclasses import dataclass, field
from typing import Any

from pydantic import ValidationError
from starlette.concurrency import run_in_threadpool
from starlette.requests import Request
from starlette.responses import JSONResponse, Response
from starlette.websockets import WebSocket

from touchstone.config import ConfigError
from touchstone.permissions import PermissionDenied

LOGIN = "tailscale-user-login"
#: When an answer was true, where there is no body to say it.
AT = "touchstone-at"
#: Set by whoever can put an answer together from an earlier one and what is new in it.
PARTS = "touchstone-parts"
#: Seconds an answer may be held back until it is another one than the asker has, and between two
#: looks whether it is. A look that takes long is taken less often.
_HELD, _LEAST, _MOST, _EASE = 50, 0.25, 2, 24
_WAIT = re.compile(r"\bwait=(\d{1,3})\b")
#: Earlier answers in parts, of which it is known what was in them.
_EARLIER = 16
#: Addresses whose last answer is kept for all who wait for the next one.
_SHARED = 64
#: Bytes in what the app may send.
_BODY = 20_000
#: The types of what the app sends. Browsers ask first before they send either to another site, and
#: get no answer.
JSON, FILE = "application/json", "application/octet-stream"


def wished(request: Request) -> int:
    """Seconds that the asker would wait for something new."""
    found = _WAIT.search(request.headers.get("prefer", ""))
    return min(int(found[1]), _HELD) if found else 0


class _Writes:
    """How often something was changed here. What was known before that no longer counts."""

    def __init__(self) -> None:
        self.count = 0


@dataclass(frozen=True, slots=True)
class _Look:
    told: dict[str, Any]
    tag: str
    #: The tag of each part, where the answer has parts.
    parts: dict[str, str]
    at: str
    #: Until when it is new enough for somebody who waits, and after how many changes it was made.
    until: float
    writes: int


class _Looks:
    """One look for all who wait at the same address, however many devices that are."""

    def __init__(self, writes: _Writes, seal: Callable[[Any], tuple[str, dict[str, str]]]) -> None:
        self._writes, self._seal = writes, seal
        self._known: OrderedDict[str, _Look] = OrderedDict()
        self._locks: dict[str, threading.Lock] = {}
        self._lock = threading.Lock()

    def take(self, key: str, ask: Callable[[], dict[str, Any]], may_share: bool) -> _Look:
        if not may_share:
            return self._keep(key, ask)
        with self._lock:
            going = self._locks.setdefault(key, threading.Lock())
        with going:
            found = self._known.get(key)
            if found and time.monotonic() < found.until and found.writes == self._writes.count:
                return found
            return self._keep(key, ask)

    def _keep(self, key: str, ask: Callable[[], dict[str, Any]]) -> _Look:
        writes, began = self._writes.count, time.monotonic()
        at = dt.datetime.now(dt.UTC).isoformat(timespec="milliseconds")
        told = ask()
        tag, parts = self._seal(told)
        now = time.monotonic()
        made = _Look(told, tag, parts, at, now + _rest(now - began), writes)
        with self._lock:
            self._known[key] = made
            self._known.move_to_end(key)
            while len(self._known) > _SHARED:
                gone, _ = self._known.popitem(last=False)
                self._locks.pop(gone, None)
        return made


def _rest(took: float) -> float:
    return min(max(_LEAST, _EASE * took), _MOST)


@dataclass(frozen=True, slots=True)
class Gate:
    #: Tailscale logins.
    allowed: tuple[str, ...]
    #: Whether requests without one are answered too, which then come from this machine.
    local: bool
    _writes: _Writes = field(default_factory=_Writes, compare=False, repr=False)

    def admits(self, line: WebSocket) -> bool:
        """Whether an open line may begin. A web page may try one anywhere, and says so."""
        login = line.headers.get(LOGIN)
        if "origin" in line.headers:
            return False
        if login is None:
            return self.local
        return login.casefold() in {name.casefold() for name in self.allowed}

    def guarded(self, answer: Callable[[Request], Response]) -> Callable[..., Response]:
        names = {name.casefold() for name in self.allowed}

        def endpoint(request: Request) -> Response:
            login = request.headers.get(LOGIN)
            if login is None and not self.local:
                return JSONResponse({"problem": "nobody says who asks"}, 401)
            if login is not None and login.casefold() not in names:
                return JSONResponse({"problem": "this account may not look"}, 403)
            try:
                return answer(request)
            except PermissionDenied as error:
                return JSONResponse({"problem": str(error)}, 403)
            except ValidationError:
                return JSONResponse({"problem": "this was not understood"}, 422)
            except ConfigError as error:
                return JSONResponse({"problem": str(error)}, 422)

        return endpoint

    def read(
        self,
        answer: Callable[[Request], dict[str, Any]],
        parts: str = "",
        passing: Callable[[dict[str, Any]], dict[str, Any]] = lambda part: part,
    ) -> Callable[[Request], Awaitable[Response]]:
        """What changes by itself. Whoever has it already can wait for the next one.

        `parts` names the list that makes up the answer, of things with a name: then only those are
        sent that are new to the asker. `passing` is one of them without what says nothing new,
        such as when it was looked at.
        """
        earlier: OrderedDict[str, dict[str, str]] = OrderedDict()

        def seal(told: dict[str, Any]) -> tuple[str, dict[str, str]]:
            if not parts:
                return _digest(told), {}
            now = {each["name"]: _digest(passing(each)) for each in told[parts]}
            return _digest([told | {parts: None}, list(now.items())]), now

        looks = _Looks(self._writes, seal)

        def body(look: _Look, request: Request) -> dict[str, Any]:
            have = _bare(request.headers.get("if-none-match", ""))
            before = earlier.get(have) if parts and PARTS in request.headers else None
            if before is None:
                return look.told
            new = [
                each
                for each in look.told[parts]
                if before.get(each["name"]) != look.parts[each["name"]]
            ]
            return look.told | {parts: new, "order": list(look.parts)}

        def made(request: Request) -> Response:
            key = f"{request.url.path}?{request.url.query}"
            # Who has nothing yet gets what is true now.
            waits = wished(request) > 0 and "if-none-match" in request.headers
            look = looks.take(key, lambda: answer(request), may_share=waits)
            if parts:
                earlier[look.tag] = look.parts
                earlier.move_to_end(look.tag)
                while len(earlier) > _EARLIER:
                    earlier.popitem(last=False)
            headers = {"Cache-Control": "no-store", "ETag": f'W/"{look.tag}"', AT: look.at}
            # Whoever has this answer already is told only that it still holds, and since when.
            if _bare(request.headers.get("if-none-match", "")) == look.tag:
                return Response(status_code=304, headers=headers)
            return JSONResponse({"at": look.at} | body(look, request), headers=headers)

        guarded = self.guarded(made)

        async def endpoint(request: Request) -> Response:
            wait = wished(request)
            until = time.monotonic() + wait
            while True:
                began = time.monotonic()
                found = await run_in_threadpool(guarded, request)
                now = time.monotonic()
                if found.status_code != 304 or now >= until or await request.is_disconnected():
                    break
                await asyncio.sleep(min(_rest(now - began), until - now))
            if wait:
                found.headers["Preference-Applied"] = f"wait={wait}"
            return found

        return endpoint

    def writing(
        self, answer: Callable[[Request, bytes, str], Response], kind: str = JSON, most: int = _BODY
    ) -> Callable[..., Any]:
        """For what changes something: at `most` so many bytes, and never sent by a web page."""

        async def endpoint(request: Request) -> Response:
            body = bytearray()
            async for part in request.stream():
                body += part
                if len(body) > most:
                    return JSONResponse({"problem": "this is too long"}, 413)
            if request.headers.get("content-type", "").partition(";")[0] != kind:
                return JSONResponse({"problem": f"send {kind}"}, 415)

            def made(request: Request) -> Response:
                try:
                    return answer(request, bytes(body), request.headers.get(LOGIN, "this computer"))
                finally:
                    self._writes.count += 1

            return await run_in_threadpool(self.guarded(made), request)

        return endpoint


def _digest(told: Any) -> str:
    return hashlib.sha256(json.dumps(told, separators=(",", ":")).encode()).hexdigest()[:32]


def _bare(tag: str) -> str:
    """Without what a proxy may have put around it."""
    return tag.removeprefix("W/").strip('"')
