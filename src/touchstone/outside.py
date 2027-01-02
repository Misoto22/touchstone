"""How the projects do out there, over HTTP: in Apple's stores, and in search."""

from typing import Any

from starlette.requests import Request
from starlette.responses import Response
from starlette.routing import Route

from touchstone import links
from touchstone.config import ConfigError
from touchstone.control.routes import Control
from touchstone.gate import Gate
from touchstone.links import Link
from touchstone.search import Sites
from touchstone.serving import Desk
from touchstone.storefront import Storefront


def routes(desk: Desk, control: Control, gate: Gate) -> list[Route]:
    settings = control.settings
    storefront, sites = Storefront(is_on=settings.app_store), Sites(settings.search_account)
    storefront.keep_in(control.lately)
    sites.keep_in(control.lately)

    def shown() -> list[Any]:
        return [each for each in desk.lately() if each.shelf != "hidden"]

    def releases(request: Request) -> dict[str, Any]:
        return storefront.told(links.read().app, (each.name for each in shown()))

    def search(request: Request) -> dict[str, Any]:
        # What answers a health check is often no website, so only what GitHub shows counts.
        homepages = [
            (project.name, place.development.homepage)
            for project in shown()
            for place in project.repositories
            if place.development and place.development.homepage
        ]
        return sites.told(links.read().site, homepages)

    def link(request: Request, body: bytes, by: str) -> Response:
        wish = Link.model_validate_json(body)
        if wish.project not in ("", "-", *(each.name for each in desk.projects())):
            raise ConfigError("there is no such project")
        control.note(by, f"link {wish.kind}", f"{wish.id} to {wish.project or 'what it finds'}")
        links.link(wish)
        return Response(status_code=204)

    return [
        Route("/v1/releases", gate.read(releases)),
        Route("/v1/search", gate.read(search)),
        Route("/v1/links", gate.writing(link), methods=["POST"]),
    ]
