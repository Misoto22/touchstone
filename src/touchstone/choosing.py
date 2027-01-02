"""Models over HTTP, for the phone app: what is left of each, who works, and what it took."""

import time
from typing import Annotated, Any

from pydantic import StringConstraints
from starlette.requests import Request
from starlette.responses import JSONResponse, Response
from starlette.routing import Route

from touchstone import choices
from touchstone.choices import Choice
from touchstone.config import ConfigError
from touchstone.gate import Gate
from touchstone.providers import Providers
from touchstone.records import Record
from touchstone.serving import Desk
from touchstone.usage import Usage

_PARTS = ("author", "reviewer", "scout", "spare")
#: Days of use that are told at most, and usually.
_LONGEST, _USUAL = 90, 30
#: Seconds the count of what was used is told again as it is.
_COUNTED = 20


class Switched(Record):
    account: str


Title = Annotated[
    str, StringConstraints(strip_whitespace=True, max_length=30, pattern=r"^[^\x00-\x1f\x7f]*$")
]


class Added(Record):
    name: Annotated[Title, StringConstraints(min_length=1)]


class Called(Record):
    machine: str
    account: str = choices.USUAL
    #: Empty: as it was called before.
    name: Title


def routes(desk: Desk, providers: Providers, usage: Usage, gate: Gate) -> list[Route]:
    def told(request: Request) -> dict[str, Any]:
        return {"providers": [each.model_dump(mode="json") for each in providers.told()]}

    def switch(request: Request, body: bytes, by: str) -> Response:
        if request.path_params["provider"] != "claude":
            raise ConfigError("only Claude has several accounts here")
        name = Switched.model_validate_json(body).account
        desk.note(by, "account", name)
        choices.use_account(name)
        providers.turn_to(name)
        return Response(status_code=204)

    def add(request: Request, body: bytes, by: str) -> Response:
        if request.path_params["provider"] != "claude":
            raise ConfigError("only Claude has several accounts here")
        title = Added.model_validate_json(body).name
        name = choices.add_account(title)
        choices.call(choices.login("claude", providers.here, name), title)
        desk.note(by, "account added", name)
        return JSONResponse({"account": name})

    def call(request: Request, body: bytes, by: str) -> Response:
        provider, wish = request.path_params["provider"], Called.model_validate_json(body)
        if not providers.has(provider, wish.machine, wish.account):
            raise ConfigError("there is no such account")
        login = choices.login(provider, wish.machine, wish.account)
        desk.note(by, "account named", login)
        choices.call(login, wish.name)
        return Response(status_code=204)

    def choose(request: Request, body: bytes, by: str) -> Response:
        return _choose(request, Choice.model_validate_json(body), by)

    def take_back(request: Request, _: bytes, by: str) -> Response:
        return _choose(request, None, by)

    def _choose(request: Request, choice: Choice | None, by: str) -> Response:
        at = request.path_params
        if at["part"] not in _PARTS:
            raise ConfigError("there is no such role")
        desk.choose(f"{at['owner']}/{at['name']}", at["part"], choice, by)
        return Response(status_code=204)

    counted: dict[int, tuple[float, dict[str, Any]]] = {}

    def used(request: Request) -> dict[str, Any]:
        """Counting takes a second, and sessions that go on add to it all the time."""
        asked = request.query_params.get("days", "")
        days = min(max(int(asked), 1), _LONGEST) if asked.isdecimal() else _USUAL
        at, told = counted.get(days, (float("-inf"), {}))
        if time.monotonic() - at > _COUNTED or told["is_reading"]:
            counted[days] = (time.monotonic(), told := usage.told(days))
        return told

    one = "/v1/repositories/{owner}/{name}/models/{part}"
    return [
        Route("/v1/models", gate.read(told)),
        Route("/v1/models/{provider}/account", gate.writing(switch), methods=["POST"]),
        Route("/v1/models/{provider}/accounts", gate.writing(add), methods=["POST"]),
        Route("/v1/models/{provider}/name", gate.writing(call), methods=["POST"]),
        Route(one, gate.writing(choose), methods=["POST"]),
        Route(one, gate.writing(take_back), methods=["DELETE"]),
        Route("/v1/usage", gate.read(used)),
    ]
