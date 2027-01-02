"""The files of the folder that a session works in, or of a checkout: to look at, and to change.

What is in a file goes out as bytes behind one line about them, and never as what the file itself
says it is: a page that somebody wrote must not become a page of this address.
"""

import base64
import json
from collections.abc import Callable
from importlib.resources import files
from typing import Annotated, Any, Self

from pydantic import StringConstraints, model_validator
from starlette.requests import Request
from starlette.responses import JSONResponse, Response
from starlette.routing import BaseRoute, Route

from touchstone.config import ConfigError
from touchstone.control.sessions import Sessions, Talk
from touchstone.gate import FILE, Gate
from touchstone.records import Record

#: Bytes of a file that is written from the app. `there_files.py` has the same as `WRITTEN`.
_WRITTEN = 4_000_000
#: No page is made of it, and nobody on the way keeps it.
_SAFE = {
    "Cache-Control": "no-store",
    "X-Content-Type-Options": "nosniff",
    "Content-Disposition": "attachment",
    "Content-Security-Policy": "default-src 'none'; sandbox",
}


class Wanted(Record):
    """Whose folder it is: that of a session, or a checkout by its place."""

    provider: str = ""
    session: str = ""
    folder: Annotated[str, StringConstraints(max_length=500)] = ""
    path: Annotated[str, StringConstraints(max_length=1_000)] = ""
    #: Where the part begins that is asked for.
    start: int = 0
    #: The version that the asker has, or the one that it changed.
    tag: Annotated[str, StringConstraints(max_length=100)] = ""
    #: The owner was told that it often holds a secret, and wants it all the same.
    meant: bool = False

    @model_validator(mode="after")
    def _is_of_one(self) -> Self:
        if bool(self.session) == bool(self.folder):
            raise ValueError("it is of a session or of a folder")
        if self.start < 0:
            raise ValueError("nothing is before the beginning")
        return self


class Files:
    def __init__(self, sessions: Sessions) -> None:
        self._sessions = sessions
        self._script = files(__package__).joinpath("there_files.py").read_text(encoding="utf-8")

    def names(self, machine: str, wanted: Wanted) -> dict[str, Any]:
        return self._ask(machine, "names", wanted)

    def read(self, machine: str, wanted: Wanted) -> dict[str, Any]:
        return self._ask(
            machine,
            "file",
            wanted,
            path=wanted.path,
            start=wanted.start,
            have=wanted.tag,
            is_meant=wanted.meant,
        )

    def write(self, machine: str, wanted: Wanted, data: bytes) -> dict[str, Any]:
        sent = base64.b64encode(data).decode()
        about = {"path": wanted.path, "tag": wanted.tag, "is_meant": wanted.meant}
        return self._ask(machine, "write", wanted, **about, data=sent)

    def _ask(self, machine: str, deed: str, wanted: Wanted, **given: Any) -> dict[str, Any]:
        folder = self._folder(machine, wanted)
        return self._sessions.ask(machine, deed, also=self._script, folder=folder, **given)

    def _folder(self, machine: str, wanted: Wanted) -> str:
        """Only one that is known here already. A place that was merely sent opens nothing."""
        if not wanted.session:
            if wanted.folder not in self._sessions.folders(machine):
                raise ConfigError("this folder is not known on that machine; look again")
            return wanted.folder
        talk = Talk.model_validate({"provider": wanted.provider, "id": wanted.session})
        return self._sessions.folder_of(machine, talk)


def routes(
    shelf: Files, gate: Gate, note: Callable[[str, str, str], None], is_on: bool
) -> list[BaseRoute]:
    def asked(request: Request) -> tuple[str, Wanted]:
        if not is_on:
            raise ConfigError("sessions are switched off in machines.toml")
        return request.path_params["machine"], Wanted.model_validate(dict(request.query_params))

    def names(request: Request) -> dict[str, Any]:
        return shelf.names(*asked(request))

    def read(request: Request) -> Response:
        told = shelf.read(*asked(request))
        if told.get("is_known"):
            return Response(status_code=304, headers=_SAFE)
        data = base64.b64decode(told.pop("data", ""))
        about = json.dumps(told).encode()
        # What is packed already takes time to pack again, and gets no smaller.
        plain = {} if told.get("form") == "text" else {"Content-Encoding": "identity"}
        return Response(about + b"\n" + data, media_type=FILE, headers=_SAFE | plain)

    def write(request: Request, body: bytes, by: str) -> Response:
        machine, wanted = asked(request)
        told = shelf.write(machine, wanted, body)
        if told["is_changed"]:
            return JSONResponse(
                {"problem": "this file was changed since it was read", "tag": told["tag"]}, 409
            )
        # Where it is, and never what is in it.
        note(by, "file written", f"{machine} {wanted.session or wanted.folder} {wanted.path}")
        return JSONResponse({"tag": told["tag"]})

    one = "/v1/files/{machine}"
    return [
        Route(f"{one}/names", gate.read(names)),
        Route(f"{one}/content", gate.guarded(read)),
        Route(f"{one}/content", gate.writing(write, kind=FILE, most=_WRITTEN), methods=["PUT"]),
    ]
