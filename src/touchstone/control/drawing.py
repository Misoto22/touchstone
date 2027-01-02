"""Pictures, local models and the providers of both over HTTP, for the apps."""

from typing import Any

from starlette.requests import Request
from starlette.responses import JSONResponse, Response
from starlette.routing import Route

from touchstone.control.local import Change
from touchstone.control.routes import Control
from touchstone.gate import Gate
from touchstone.studios.kinds import File, Wish
from touchstone.studios.places import Again, Given

#: A file never changes once it is made, so whoever has it need not ask again.
_KEPT = {"Cache-Control": "private, max-age=31536000, immutable"}


def routes(control: Control, gate: Gate) -> list[Route]:
    places, local = control.pictures, control.local

    def models(request: Request) -> dict[str, Any]:
        return {"machines": [each.model_dump(mode="json") for each in local.told()]}

    def change(request: Request, body: bytes, by: str) -> Response:
        machine, wish = request.path_params["machine"], Change.model_validate_json(body)
        what = "model loaded" if wish.load else "model unloaded"
        control.note(by, what, f"{machine}: {wish.model}")
        local.change(machine, wish)
        return Response(status_code=204)

    def studios(request: Request) -> dict[str, Any]:
        return {"studios": [each.model_dump(mode="json") for each in places.told()]}

    def gallery(request: Request) -> dict[str, Any]:
        return {"works": places.made()}

    def draw(request: Request, body: bytes, by: str) -> Response:
        studio, wish = request.path_params["studio"], Wish.model_validate_json(body)
        cost = f", {wish.cost} dollars" if wish.cost else ""
        control.note(by, "picture asked for", f"{studio}: {wish.number} of {wish.model}{cost}")
        return JSONResponse({"works": places.draw(studio, wish, control.sent.find)}, 201)

    def again(request: Request, body: bytes, by: str) -> Response:
        at, wish = request.path_params, Again.model_validate_json(body)
        cost = f", {wish.cost} dollars" if wish.cost else ""
        control.note(by, "picture asked for again", f"{at['studio']}/{at['work']}{cost}")
        return JSONResponse({"works": places.again(at["studio"], at["work"], wish)}, 201)

    def stop(request: Request, _: bytes, by: str) -> Response:
        at = request.path_params
        control.note(by, "picture stopped", f"{at['studio']}/{at['work']}")
        places.stop(at["studio"], at["work"])
        return Response(status_code=204)

    def front(request: Request, _: bytes, by: str) -> Response:
        at = request.path_params
        control.note(by, "picture moved to the front", f"{at['studio']}/{at['work']}")
        places.front(at["studio"], at["work"])
        return Response(status_code=204)

    def look(request: Request) -> Response:
        at = request.path_params
        data, kind = places.look(at["studio"], at["work"])
        return Response(data, media_type=kind, headers={"Cache-Control": "no-store"})

    def file(request: Request) -> Response:
        at, small = request.path_params, "small" in request.query_params
        found: File = (places.small if small else places.file)(
            at["studio"], at["work"], at["number"]
        )
        return Response(found[0], media_type=found[1], headers=_KEPT)

    def setups(request: Request) -> dict[str, Any]:
        return {"setups": [each.model_dump(mode="json") for each in places.setups()]}

    def set_up(request: Request, body: bytes, by: str) -> Response:
        provider = request.path_params["provider"]
        control.note(by, "provider set up", provider)
        places.set_up(provider, Given.model_validate_json(body))
        return Response(status_code=204)

    def take_away(request: Request, _: bytes, by: str) -> Response:
        provider = request.path_params["provider"]
        control.note(by, "provider taken away", provider)
        places.take_away(provider)
        return Response(status_code=204)

    one = "/v1/pictures/{studio}/{work}"
    return [
        Route("/v1/local", gate.read(models)),
        Route("/v1/local/{machine}", gate.writing(change), methods=["POST"]),
        Route("/v1/pictures", gate.read(studios)),
        Route("/v1/gallery", gate.read(gallery)),
        Route("/v1/pictures/{studio}", gate.writing(draw), methods=["POST"]),
        Route(f"{one}/again", gate.writing(again), methods=["POST"]),
        Route(f"{one}/stop", gate.writing(stop), methods=["POST"]),
        Route(f"{one}/front", gate.writing(front), methods=["POST"]),
        Route(f"{one}/look", gate.guarded(look)),
        Route(f"{one}/{{number:int}}", gate.guarded(file)),
        Route("/v1/setups", gate.read(setups)),
        Route("/v1/setups/{provider}", gate.writing(set_up), methods=["POST"]),
        Route("/v1/setups/{provider}", gate.writing(take_away), methods=["DELETE"]),
    ]
