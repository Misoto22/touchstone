"""The stewards and the conventions over HTTP, for the phone app."""

import datetime as dt
import secrets
from collections.abc import Callable
from typing import Any
from urllib.parse import urlsplit

from starlette.requests import Request
from starlette.responses import JSONResponse, Response
from starlette.routing import Route

from touchstone import cloudflare, cloudflare_view, conventions, deployed
from touchstone.cloudflare import Worker
from touchstone.config import ConfigError
from touchstone.control.routes import Control
from touchstone.conventions import Changed, Rules
from touchstone.gate import Gate
from touchstone.prices import Tokens
from touchstone.serving import Desk, Project
from touchstone.stewards import Said, Stewards
from touchstone.usage import Usage


def routes(desk: Desk, control: Control, usage: Usage, gate: Gate) -> list[Route]:
    def project(name: str) -> dict[str, Any] | None:
        found = next((each for each in desk.projects() if each.name == name), None)
        return found.model_dump(mode="json") if found else None

    def counting(what: str) -> Callable[[str, str, Tokens], None]:
        def count(provider: str, model: str, tokens: Tokens) -> None:
            # It keeps no record with its program, like all our sessions.
            now = dt.datetime.now(dt.UTC)
            usage.add(provider, model, what, tokens, now, secrets.token_hex(8))

        return count

    control.sessions.names.count = counting("sessions")
    stewards = Stewards(
        control.settings.steward,
        control.sessions,
        control.outbox.put,
        project,
        control.note,
        counting("stewards"),
    )

    def project_of(repository: str) -> tuple[str, bool]:
        for each in desk.lately():
            for place in each.repositories:
                # A folder only says the name of its repository.
                if repository in (place.repository, place.repository.partition("/")[2]):
                    return each.name, len(each.repositories) == 1
        return repository.rpartition("/")[2], True

    control.sessions.project_of = project_of
    control.names = lambda: [each.name for each in desk.lately() if each.shelf != "hidden"]

    def rules(request: Request) -> dict[str, Any]:
        common, own = conventions.everywhere()
        projects = [each.model_dump(mode="json") for each in desk.projects()]
        shown = [each for each in projects if each["shelf"] != "hidden"]
        there = control.sessions.told()["environments"] if control.settings.sessions else []
        return {
            "usual": Rules().model_dump(mode="json"),
            "common": common.model_dump(mode="json"),
            "projects": {name: each.model_dump(mode="json") for name, each in own.items()},
            "strays": conventions.strays(shown, [each for each in there if each["root"]]),
        }

    def set_rules(request: Request, body: bytes, by: str) -> Response:
        wish = Changed.model_validate_json(body)
        control.note(by, "conventions", wish.project or "all projects")
        found = project(wish.project) if wish.project else None
        if wish.project and found is None:
            raise ConfigError("there is no such project")
        places = [each["repository"] for each in found["repositories"]] if found else []
        conventions.change(wish, places)
        return Response(status_code=204)

    def open_() -> Stewards:
        if not control.settings.sessions:
            raise ConfigError("sessions are switched off in machines.toml")
        return stewards

    def told(request: Request) -> dict[str, Any]:
        return open_().told(request.path_params["project"])

    def ask(request: Request, body: bytes, by: str) -> Response:
        open_().ask(request.path_params["project"], Said.model_validate_json(body or b"{}"), by)
        return Response(status_code=202)

    def order(request: Request, _: bytes, by: str) -> Response:
        at = request.path_params
        return JSONResponse(open_().carry_out(at["project"], at["number"], by), 201)

    answers, cloud = deployed.Answers(), cloudflare_view.Cloudflare(control)
    control.lately.add("answers", answers)

    def shown() -> list[Project]:
        return [each for each in desk.lately() if each.shelf != "hidden"]

    def own_workers() -> dict[str, tuple[Worker, ...]]:
        """Of each repository."""
        return cloudflare.owned(
            cloud.workers.told().value or (),
            {
                place.repository: place.development.relations.workers if place.development else ()
                for each in shown()
                for place in each.repositories
            },
        )

    def owners() -> cloudflare_view.Owners:
        own, workers, hosts = own_workers(), {}, {}
        for each in shown():
            for place in each.repositories:
                found = own.get(place.repository, ())
                workers |= {worker.name: each.name for worker in found}
                names = [name for worker in found for name in worker.domains]
                if place.development and place.development.homepage:
                    names.append(urlsplit(place.development.homepage).hostname or "")
                hosts |= {name: each.name for name in names if name}
        return cloudflare_view.Owners(workers, hosts)

    def deployments(request: Request) -> dict[str, Any]:
        places, own = [], own_workers()
        for each in shown():
            repositories = [place.model_dump(mode="json") for place in each.repositories]
            states, known = control.machines.states(), control.settings.production
            for found in deployed.everywhere(repositories, states, answers, known, own):
                places.append({"project": each.name} | found.model_dump(mode="json"))
        return {"places": places, "problem": cloud.workers.told().problem}

    one = "/v1/stewards/{project}"
    return [
        Route("/v1/deployments", gate.read(deployments)),
        *cloudflare_view.routes(control, cloud, owners, gate),
        Route("/v1/conventions", gate.read(rules)),
        Route("/v1/conventions", gate.writing(set_rules), methods=["POST"]),
        Route(one, gate.read(told)),
        Route(one, gate.writing(ask), methods=["POST"]),
        Route(f"{one}/orders/{{number:int}}", gate.writing(order), methods=["POST"]),
    ]
