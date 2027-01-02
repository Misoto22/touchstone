"""Icons that the owner chose themselves, for projects and for folders that are none."""

import hashlib
from pathlib import Path
from typing import Any
from urllib.parse import quote, unquote

from starlette.requests import Request
from starlette.responses import JSONResponse, Response
from starlette.routing import Route

from touchstone.config import ConfigError
from touchstone.control.routes import Control
from touchstone.gate import FILE, Gate
from touchstone.icons import PNG
from touchstone.machine import states_directory

#: Bytes of one, and its pixels on a side.
MOST, _SIDE = 2_000_000, 1024
#: Characters of a name. Written as a file name, each may take nine bytes or more.
_LONGEST = 60


class OwnIcons:
    """One file each, whose name is the name it belongs to."""

    def __init__(self) -> None:
        self._folder = states_directory() / "icons"

    def all(self) -> dict[str, str]:
        """By name, a word that changes with the picture."""
        found = self._folder.glob("*.png") if self._folder.is_dir() else ()
        return {
            unquote(each.name.removesuffix(".png")): hashlib.sha256(each.read_bytes()).hexdigest()[
                :16
            ]
            for each in sorted(found)
        }

    def read(self, name: str) -> bytes:
        try:
            return self._path(name).read_bytes()
        except FileNotFoundError:
            return b""

    def put(self, name: str, picture: bytes) -> None:
        width, height = (int.from_bytes(picture[at : at + 4]) for at in (16, 20))
        if not picture.startswith(PNG) or picture[12:16] != b"IHDR":
            raise ConfigError("an icon is a PNG")
        if width != height or not 0 < width <= _SIDE:
            raise ConfigError(f"an icon is a square of at most {_SIDE} pixels")
        path = self._path(name)
        path.parent.mkdir(parents=True, exist_ok=True)
        fresh = path.with_name(f"{path.name}.new")
        fresh.write_bytes(picture)
        fresh.replace(path)

    def remove(self, name: str) -> None:
        self._path(name).unlink(missing_ok=True)

    def _path(self, name: str) -> Path:
        # A folder is called alike on every machine, whatever case it is written in there.
        plain = quote(name.strip().casefold(), safe=" ")
        if not plain or len(name) > _LONGEST or len(plain) > 240:
            raise ConfigError("this name cannot have an icon")
        return self._folder / f"{plain}.png"


def routes(control: Control, gate: Gate) -> list[Route]:
    icons = OwnIcons()

    def told(request: Request) -> dict[str, Any]:
        return {"icons": icons.all()}

    def icon(request: Request) -> Response:
        found = icons.read(request.path_params["name"])
        if not found:
            return JSONResponse({"problem": "there is no icon"}, 404)
        headers = {"Cache-Control": "no-store", "X-Content-Type-Options": "nosniff"}
        return Response(found, media_type="image/png", headers=headers)

    def put(request: Request, body: bytes, by: str) -> Response:
        name = request.path_params["name"]
        icons.put(name, body)
        control.note(by, "icon chosen", name)
        return Response(status_code=204)

    def remove(request: Request, _: bytes, by: str) -> Response:
        name = request.path_params["name"]
        icons.remove(name)
        control.note(by, "icon removed", name)
        return Response(status_code=204)

    one = "/v1/icons/{name:path}"
    return [
        Route("/v1/icons", gate.read(told)),
        Route(one, gate.guarded(icon)),
        Route(one, gate.writing(put, kind=FILE, most=MOST), methods=["PUT"]),
        Route(one, gate.writing(remove), methods=["DELETE"]),
    ]
