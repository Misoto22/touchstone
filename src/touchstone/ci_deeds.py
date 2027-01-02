"""What the owner does with the CI over HTTP: deploy, run again, stop, say yes to a deployment.

Each of these costs something or changes what people use. So it is done once, when somebody asks
for it, and is never tried again by itself.
"""

from collections.abc import Callable, Mapping
from pathlib import PurePosixPath
from typing import Annotated, Any, Literal

from pydantic import Field, StringConstraints
from starlette.requests import Request
from starlette.responses import JSONResponse, Response
from starlette.routing import Route

from touchstone import ci_deploys, forge
from touchstone.ci_deploys import REF, Offer
from touchstone.ci_pages import shown
from touchstone.config import ConfigError
from touchstone.control import compose
from touchstone.control.routes import Control
from touchstone.forge import ForgeError
from touchstone.gate import Gate
from touchstone.records import Record
from touchstone.serving import Desk

type Send = Callable[[str, Mapping[str, Any] | None], None]
type Ref = Annotated[str, StringConstraints(pattern=REF, max_length=200)]
type Value = Annotated[str, StringConstraints(max_length=1000)]

_AGAIN = {"failed": "rerun-failed-jobs", "all": "rerun", "cancel": "cancel"}


class Wish(Record):
    """One deployment. `way` is the id of one that was offered."""

    way: Annotated[str, StringConstraints(max_length=200)]
    ref: Ref | Literal[""] = ""
    environment: Annotated[str, StringConstraints(max_length=255)] = ""
    inputs: dict[Annotated[str, StringConstraints(max_length=100)], Value] = Field(
        default_factory=dict
    )


class Answer(Record):
    """A yes or a no to what waits for one."""

    environments: Annotated[tuple[str, ...], Field(min_length=1, max_length=30)]
    is_yes: bool


def routes(desk: Desk, control: Control, gate: Gate, send: Send = forge.send) -> list[Route]:
    def offer(repository: str) -> Offer:
        told, flows = desk.actions.offered(repository)
        environments, versions = ci_deploys.read(told.value or {})
        names = tuple(each.name for each in environments)
        return Offer(
            ways=ci_deploys.ways(repository, flows or (), control.settings.deploy, names),
            environments=environments,
            versions=versions,
            problem=told.problem or ("" if told.value and flows is not None else "not read yet"),
        )

    def offered(request: Request) -> Response:
        return JSONResponse(offer(shown(desk, request)).model_dump(mode="json"))

    def between(request: Request) -> Response:
        asked = request.query_params
        # Taken apart by the same rules as what is deployed.
        both = [Wish(way="", ref=asked.get(name, "")).ref for name in ("base", "head")]
        if not all(both):
            raise ConfigError("name two versions")
        try:
            found = desk.actions.between(shown(desk, request), *both)
        except ForgeError as error:
            raise ConfigError(str(error)) from None
        return JSONResponse(found.model_dump(mode="json"))

    def ask(path: str, body: Mapping[str, Any] | None = None) -> None:
        try:
            send(path, body)
        except ForgeError as error:
            raise ConfigError(str(error)) from None

    def deploy(request: Request, body: bytes, by: str) -> Response:
        repository, wish = shown(desk, request), Wish.model_validate_json(body)
        way = next((each for each in offer(repository).ways if each.id == wish.way), None)
        if way is None:
            raise ConfigError("it cannot be deployed in this way")
        if why := ci_deploys.refused(way, wish.ref, wish.environment, wish.inputs):
            raise ConfigError(why)
        about = f"{repository} {wish.ref} to {wish.environment or way.name}"
        control.note(by, "deploy", about[:300])
        if way.kind == "compose":
            machines = control.machines.shells()
            job = compose.begin(
                way.id, control.settings.deploy[way.id], wish.ref, machines, control.jobs
            )
            return JSONResponse(job.told().model_dump(mode="json"), 202)
        inputs = ci_deploys.chosen(way, wish.environment, wish.inputs)
        file = PurePosixPath(way.id).name
        ask(
            f"repos/{repository}/actions/workflows/{file}/dispatches",
            {"ref": wish.ref, "inputs": inputs},
        )
        desk.actions.again(repository)
        return Response(status_code=202)

    def act(request: Request, _: bytes, by: str) -> Response:
        repository, run = shown(desk, request), request.path_params["run"]
        deed = request.path_params["deed"]
        if deed not in _AGAIN:
            raise ConfigError("this was not understood")
        control.note(by, f"ci run {deed}", f"{repository} {run}")
        ask(f"repos/{repository}/actions/runs/{run}/{_AGAIN[deed]}")
        desk.actions.again(repository)
        return Response(status_code=202)

    def waits(repository: str, run: int) -> list[dict[str, Any]]:
        try:
            return desk.actions.waiting(repository, run)
        except ForgeError as error:
            raise ConfigError(str(error)) from None

    def waiting(request: Request) -> Response:
        found = waits(shown(desk, request), request.path_params["run"])
        told = [
            {"name": each["environment"]["name"], "may": each["current_user_can_approve"]}
            for each in found
        ]
        return JSONResponse({"environments": told})

    def answer(request: Request, body: bytes, by: str) -> Response:
        repository, run = shown(desk, request), request.path_params["run"]
        said = Answer.model_validate_json(body)
        known = {each["environment"]["name"]: each for each in waits(repository, run)}
        meant = [known.get(name) for name in said.environments]
        if any(each is None or not each["current_user_can_approve"] for each in meant):
            raise ConfigError("this does not wait for you")
        word = "approve" if said.is_yes else "reject"
        control.note(by, f"ci {word}", f"{repository} {run} {', '.join(said.environments)}"[:300])
        ask(
            f"repos/{repository}/actions/runs/{run}/pending_deployments",
            {
                "environment_ids": [each["environment"]["id"] for each in meant if each],
                "state": "approved" if said.is_yes else "rejected",
                "comment": "",
            },
        )
        desk.actions.again(repository)
        return Response(status_code=202)

    base = "/v1/repositories/{owner}/{name}"
    run = f"{base}/workflows/{{run:int}}"
    return [
        Route(f"{base}/deploys", gate.guarded(offered)),
        Route(f"{base}/deploys", gate.writing(deploy), methods=["POST"]),
        Route(f"{base}/between", gate.guarded(between)),
        Route(f"{run}/approval", gate.guarded(waiting)),
        Route(f"{run}/approval", gate.writing(answer), methods=["POST"]),
        Route(f"{run}/{{deed}}", gate.writing(act), methods=["POST"]),
    ]
