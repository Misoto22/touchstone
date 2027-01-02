"""All of Cloudflare as the app shows it: costs, Workers, what is kept and the sites, put together
from answers that are each kept by themselves, so that none waits for another.
"""

import datetime as dt
import math
from collections import defaultdict
from collections.abc import Callable, Iterable, Mapping, Sequence
from dataclasses import dataclass
from typing import Any

from starlette.requests import Request
from starlette.responses import Response
from starlette.routing import Route

from touchstone import (
    cloudflare,
    cloudflare_deeds,
    cloudflare_sites,
    cloudflare_traffic,
    cloudflare_worker,
)
from touchstone.cloudflare import Worker
from touchstone.cloudflare_bill import Bill, Bills
from touchstone.cloudflare_sites import Look, Zone
from touchstone.cloudflare_traffic import HOURS, Point, Seen, Traffic
from touchstone.cloudflare_worker import Binding, Details
from touchstone.config import ConfigError
from touchstone.control.routes import Control
from touchstone.gate import Gate
from touchstone.kept import Kept
from touchstone.records import Record

_MINUTES, _DAY = 60, 86_400


class Wish(Record):
    """A version that is to run again, and the one that the owner saw running."""

    version: str
    instead_of: str


@dataclass(frozen=True, slots=True)
class Owners:
    """The project of each Worker, by its name, and of each website, by its host."""

    workers: Mapping[str, str]
    hosts: Mapping[str, str]


class Cloudflare:
    """Nothing is asked where the owner has not switched it on."""

    def __init__(self, control: Control) -> None:
        self._is_on = control.settings.cloudflare
        self._note = control.note
        self.workers = cloudflare.Workers(is_on=self._is_on)
        self._bills = Bills(is_on=self._is_on)
        self._traffic = Kept(
            lambda _: cloudflare_traffic.read(dt.datetime.now(dt.UTC)),
            fresh=5 * _MINUTES,
            at_once=1,
            kind=Seen,
        )
        self._zones = Kept(
            lambda _: cloudflare_sites.listed(), fresh=_DAY / 24, at_once=1, kind=tuple[Zone, ...]
        )
        # One question for each of them, which is why it is asked only once a day.
        self._looks = Kept(
            lambda key: cloudflare_sites.look(*key), fresh=_DAY, at_once=2, kind=Look
        )
        self._bindings = Kept(
            lambda key: cloudflare_worker.bindings(*key),
            fresh=_DAY,
            at_once=2,
            kind=tuple[Binding, ...],
        )
        self._details = Kept(
            lambda key: cloudflare_worker.read(*key), fresh=_MINUTES, at_once=2, kind=Details
        )
        self.workers.keep_in(control.lately)
        self._bills.keep_in(control.lately)
        for name, kept in {
            "cloudflare-traffic": self._traffic,
            "cloudflare-zones": self._zones,
            "cloudflare-looks": self._looks,
            "cloudflare-bindings": self._bindings,
        }.items():
            control.lately.add(name, kept)

    def told(self, owners: Owners) -> dict[str, Any]:
        if not self._is_on:
            return _OFF
        bills, workers = self._bills.told(), self.workers.told()
        traffic, zones = self._traffic.of("all"), self._zones.of("all")
        seen = traffic.value or Seen()
        withheld = {
            "workers": traffic.value is not None and seen.workers is None,
            "sites": traffic.value is not None and seen.sites is None,
            "costs": any(each.withheld for each in bills.value or ()),
        }
        shown = [_shown(each, seen, bills.value, owners) for each in workers.value or ()]
        sites = [
            _site(
                each,
                (seen.sites or {}).get(each.id),
                self._looks.of((each.id, each.name)).value,
                owners,
            )
            for each in zones.value or ()
        ]
        return {
            "is_on": True,
            "problem": bills.problem or workers.problem or traffic.problem or zones.problem,
            "bills": None
            if bills.value is None
            else [each.model_dump(exclude={"id", "stores"}) for each in bills.value],
            "workers": None if workers.value is None else shown,
            "stores": None
            if bills.value is None
            else self._stores(bills.value, workers.value or ()),
            "sites": None if zones.value is None else sites,
            "withheld": [name for name, is_so in withheld.items() if is_so],
        }

    def _stores(self, bills: Sequence[Bill], workers: Iterable[Worker]) -> list[dict[str, Any]]:
        users: dict[tuple[str, str], list[str]] = defaultdict(list)
        for worker in workers:
            for each in self._bindings.of((worker.account, worker.name)).value or ():
                users[each.kind, each.to].append(worker.name)
        found = []
        for bill in bills:
            for store in bill.stores:
                # A queue is bound by its name, the others by what their list calls them.
                bound = users[store.kind, store.name if store.kind == "queue" else store.id]
                both = tuple(dict.fromkeys((*store.users, *bound)))
                found.append(store.model_dump() | {"account": bill.account, "users": both})
        return found

    def worker(self, id_: str) -> dict[str, Any]:
        found = self._worker(id_)
        details = self._details.of((found.account, found.name))
        seen = ((self._traffic.of("all").value or Seen()).workers or {}).get(_key(found), Traffic())
        told = details.value or Details()
        return {
            "id": id_,
            "is_known": details.value is not None,
            "problem": details.problem,
            "hours": [each.model_dump() for each in seen.hours[-HOURS:]],
            "days": [each.model_dump() for each in seen.days],
            "bindings": [self._named(each) for each in told.bindings],
            **told.model_dump(include={"deploys", "issues"}),
        }

    def site(self, id_: str) -> dict[str, Any]:
        """What takes too much room in the list of all: its last month."""
        seen = ((self._traffic.of("all").value or Seen()).sites or {}).get(id_, Traffic())
        return {
            "id": id_,
            "hours": [each.model_dump() for each in seen.hours[-HOURS:]],
            "days": [each.model_dump() for each in seen.days],
        }

    def _named(self, binding: Binding) -> dict[str, Any]:
        """With the name its owner gave to what it leads to, and not only its number."""
        stores = [each for bill in self._bills.told().value or () for each in bill.stores]
        name = next(
            (each.name for each in stores if each.kind == binding.kind and each.id == binding.to),
            "",
        )
        # A number that no list knows says nothing to anybody.
        return binding.model_dump() | {
            "leads_to": name or ("" if _is_number(binding.to) else binding.to)
        }

    def _worker(self, id_: str) -> Worker:
        found = next((each for each in self.workers.told().value or () if each.id == id_), None)
        if found is None:
            raise ConfigError("there is no such Worker")
        return found

    def put_back(self, id_: str, wish: Wish, by: str) -> None:
        worker = self._worker(id_)
        self._note(by, "cloudflare version", f"{worker.name} {wish.version}")
        try:
            cloudflare_deeds.put_back(worker.account, worker.name, wish.version, wish.instead_of)
        finally:
            self._details.forget()
            self.workers.forget()

    def purge(self, id_: str, by: str) -> None:
        zone = next((each for each in self._zones.of("all").value or () if each.id == id_), None)
        if zone is None:
            raise ConfigError("there is no such site")
        self._note(by, "cloudflare purge", zone.name)
        cloudflare_deeds.purge(zone.id)


_OFF = {
    "is_on": False,
    "problem": "",
    "bills": None,
    "workers": None,
    "stores": None,
    "sites": None,
    "withheld": [],
}


def routes(
    control: Control, view: Cloudflare, owners: Callable[[], Owners], gate: Gate
) -> list[Route]:
    """`owners` tells whose each Worker is, when it is asked."""

    def put_back(request: Request, body: bytes, by: str) -> Response:
        view.put_back(request.path_params["id"], Wish.model_validate_json(body), by)
        return Response(status_code=204)

    def purge(request: Request, _: bytes, by: str) -> Response:
        view.purge(request.path_params["id"], by)
        return Response(status_code=204)

    one, site = "/v1/cloudflare/workers/{id}", "/v1/cloudflare/sites/{id}"
    return [
        Route("/v1/cloudflare", gate.read(lambda _: view.told(owners()))),
        Route(one, gate.read(lambda request: view.worker(request.path_params["id"]))),
        Route(f"{one}/version", gate.writing(put_back), methods=["POST"]),
        Route(site, gate.read(lambda request: view.site(request.path_params["id"]))),
        Route(f"{site}/purge", gate.writing(purge), methods=["POST"]),
    ]


def _key(worker: Worker) -> str:
    return f"{worker.account} {worker.name}"


def _is_number(to: str) -> bool:
    return len(to) >= 32 and all(each in "0123456789abcdef-" for each in to)


def _shown(
    worker: Worker, seen: Seen, bills: Sequence[Bill] | None, owners: Owners
) -> dict[str, Any]:
    traffic = None if seen.workers is None else seen.workers.get(_key(worker), Traffic())
    # Its own, and that of the objects that live in it.
    costs = [
        store.cost
        for bill in bills or ()
        if bill.id == worker.account
        for store in bill.stores
        if store.kind == "objects" and worker.name in store.users
    ]
    costs += [
        part.cost
        for bill in bills or ()
        if bill.id == worker.account
        for meter in bill.meters
        if meter.product == "workers"
        for part in meter.parts
        if part.id == worker.name
    ]
    return {
        "id": worker.id,
        "name": worker.name,
        "project": owners.workers.get(worker.name, ""),
        "environment": cloudflare.stage(worker.name),
        "at": worker.at,
        "domains": worker.domains,
        "cost": math.fsum(costs),
        "middle": traffic.middle if traffic else None,
        "high": traffic.high if traffic else None,
        **_lately(traffic, ("requests", "errors")),
    }


def _site(zone: Zone, traffic: Traffic | None, look: Look | None, owners: Owners) -> dict[str, Any]:
    # Of the project whose names lie in it, where that is only one.
    within = {
        project
        for host, project in owners.hosts.items()
        if host == zone.name or host.endswith(f".{zone.name}")
    }
    return {
        "id": zone.id,
        "name": zone.name,
        "project": within.pop() if len(within) == 1 else "",
        "plan": zone.plan,
        "status": zone.status,
        "is_paused": zone.is_paused,
        "look": look.model_dump() if look else None,
        **_lately(traffic, ("requests", "errors", "edge", "bytes", "stopped")),
    }


def _lately(traffic: Traffic | None, names: tuple[str, ...]) -> dict[str, Any]:
    """Of the last 24 hours and of those before them, and the line of the requests."""
    hours = traffic.hours if traffic else ()

    def of(points: Sequence[Point]) -> dict[str, float]:
        return {name: math.fsum(getattr(each, name) for each in points) for name in names}

    return {
        "now": of(hours[-HOURS:]) if traffic else None,
        "before": of(hours[:-HOURS]) if traffic else None,
        "line": [each.requests for each in hours[-HOURS:]],
    }
