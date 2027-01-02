"""Automations over HTTP, for the phone app."""

from typing import Any

from pydantic import ValidationError
from starlette.requests import Request
from starlette.responses import JSONResponse, Response
from starlette.routing import Route

from touchstone.config import ConfigError
from touchstone.control.automations import Automations, Wanted
from touchstone.control.routes import Control
from touchstone.gate import Gate


def routes(control: Control, gate: Gate) -> list[Route]:
    def _automations() -> Automations:
        if not control.settings.sessions:
            raise ConfigError("sessions are switched off in machines.toml")
        return control.automations

    def _wanted(body: bytes) -> Wanted:
        try:
            wanted = Wanted.model_validate_json(body)
        except ValidationError as error:
            # Whoever wrote a cron expression wants to know which part is wrong.
            why = error.errors(include_url=False, include_input=False)[0]
            if why["type"] != "value_error":
                raise
            raise ConfigError(why["msg"].removeprefix("Value error, ")) from None
        if wanted.machine not in control.settings.machines:
            raise ConfigError("there is no such machine")
        return wanted

    def told(_: Request) -> dict[str, Any]:
        return _automations().told()

    def add(_: Request, body: bytes, by: str) -> Response:
        automations, wanted = _automations(), _wanted(body)
        control.note(by, "automation", f"{wanted.machine} {wanted.called()}")
        return JSONResponse({"id": automations.add(wanted)}, 201)

    def change(request: Request, body: bytes, by: str) -> Response:
        automations, wanted = _automations(), _wanted(body)
        control.note(by, "automation changed", f"{wanted.machine} {wanted.called()}")
        automations.change(request.path_params["id"], wanted)
        return Response(status_code=204)

    def remove(request: Request, _: bytes, by: str) -> Response:
        control.note(by, "automation removed", request.path_params["id"])
        _automations().remove(request.path_params["id"])
        return Response(status_code=204)

    def turn(request: Request, _: bytes, by: str) -> Response:
        on = request.method == "PUT"
        control.note(by, f"automation {'on' if on else 'off'}", request.path_params["id"])
        _automations().turn(request.path_params["id"], on=on)
        return Response(status_code=204)

    def run(request: Request, _: bytes, by: str) -> Response:
        control.note(by, "automation run", request.path_params["id"])
        _automations().run(request.path_params["id"])
        return Response(status_code=202)

    one = "/v1/automations/{id}"
    return [
        Route("/v1/automations", gate.read(told)),
        Route("/v1/automations", gate.writing(add), methods=["POST"]),
        Route(one, gate.writing(change), methods=["PUT"]),
        Route(one, gate.writing(remove), methods=["DELETE"]),
        Route(f"{one}/on", gate.writing(turn), methods=["PUT", "DELETE"]),
        Route(f"{one}/run", gate.writing(run), methods=["POST"]),
    ]
