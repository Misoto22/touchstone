"""One job of a workflow run over HTTP: what it did step by step, and what it wrote."""

import contextlib
from typing import Any

from starlette.requests import Request
from starlette.responses import JSONResponse, Response
from starlette.routing import Route

from touchstone import ci_log
from touchstone.config import ConfigError
from touchstone.forge import ForgeError
from touchstone.gate import Gate
from touchstone.serving import Desk


def shown(desk: Desk, request: Request) -> str:
    """The repository that a request is about, where it is one of those that are shown."""
    at = request.path_params
    name = f"{at['owner']}/{at['name']}"
    if not desk.shows(name):
        raise ConfigError("this repository is not shown")
    return name


def routes(desk: Desk, gate: Gate) -> list[Route]:
    def steps(request: Request) -> Response:
        at = request.path_params
        name = shown(desk, request)
        found = desk.actions.steps(name, at["run"], at["job"])
        if found is None:
            raise ConfigError("GitHub has not told this job yet")
        told = [each.model_dump(mode="json") for each in found]
        notes: tuple[str, ...] = ()
        if not found or any(each.state == "failed" for each in found):
            with contextlib.suppress(ForgeError):
                notes = desk.actions.notes(name, at["job"])
        return JSONResponse({"steps": told, "notes": notes})

    def log(request: Request) -> Response:
        asked: dict[str, Any] = {
            name: int(request.query_params[name])
            for name in ("before", "after")
            if request.query_params.get(name, "").isdecimal()
        }
        try:
            found = desk.actions.log(shown(desk, request), request.path_params["job"])
        except ForgeError as error:
            raise ConfigError(str(error)) from None
        return JSONResponse(ci_log.part(found, **asked).model_dump(mode="json"))

    one = "/v1/repositories/{owner}/{name}/workflows/{run:int}/jobs/{job:int}"
    return [Route(one, gate.guarded(steps)), Route(f"{one}/log", gate.guarded(log))]
