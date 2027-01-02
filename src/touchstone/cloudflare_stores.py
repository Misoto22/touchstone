"""Where data is kept at Cloudflare: how much, how often it is used, and by which Worker."""

from collections.abc import Callable, Iterable, Mapping
from typing import Any, Literal

from touchstone.records import Record

Kind = Literal["r2", "d1", "kv", "objects", "queue", "container"]


class Named(Record):
    """Something in one of Cloudflare's lists."""

    kind: Kind
    id: str
    name: str
    #: Workers that the list itself names.
    users: tuple[str, ...] = ()


class Store(Named):
    #: In bytes. None: nobody says.
    size: float | None = None
    #: The same on each day, the oldest first.
    sizes: tuple[float, ...] = ()
    #: Of the period. Of a database the rows, of the others how often it was asked.
    reads: float | None = None
    writes: float | None = None
    #: Where it is not told apart which it was.
    operations: float | None = None
    #: In dollars, by the end of the period.
    cost: float = 0


def _plain(id_: str, name: str) -> Callable[[Kind, Mapping[str, Any]], Named]:
    return lambda kind, told: Named(kind=kind, id=told[id_], name=told[name])


def _queue(kind: Kind, told: Mapping[str, Any]) -> Named:
    both = (*(told.get("producers") or ()), *(told.get("consumers") or ()))
    users = tuple(dict.fromkeys(each["script"] for each in both if each.get("script")))
    return Named(kind=kind, id=told["queue_id"], name=told["queue_name"], users=users)


def _objects(kind: Kind, told: Mapping[str, Any]) -> Named:
    script = told.get("script") or ""
    return Named(
        kind=kind,
        id=told["id"],
        name=told.get("class") or told["name"],
        users=(script,) if script else (),
    )


#: The words that list each kind, and what is made of an entry.
LISTS: dict[Kind, tuple[tuple[str, ...], Callable[[Kind, Mapping[str, Any]], Named]]] = {
    "r2": (("r2", "buckets", "list"), _plain("name", "name")),
    "d1": (("d1", "list"), _plain("uuid", "name")),
    "kv": (("kv", "namespaces", "list"), _plain("id", "title")),
    "objects": (("durable-objects", "namespaces", "list", "--per-page", "100"), _objects),
    "queue": (("queues", "list"), _queue),
    "container": (("containers", "applications", "list"), _plain("id", "name")),
}
#: Which meter says what of each kind.
_TOLD: dict[Kind, dict[str, str]] = {
    "r2": {"r2-stored": "size", "r2-operations": "operations"},
    "d1": {"d1-stored": "size", "d1-read": "reads", "d1-written": "writes"},
    "kv": {"kv-stored": "size", "kv-read": "reads", "kv-written": "writes"},
    "queue": {"queues": "operations"},
    "objects": {"objects-requests": "operations"},
}


def stores(
    known: Iterable[Named],
    used: Mapping[str, Mapping[str, tuple[float, float]]],
    sizes: Mapping[str, Mapping[str, tuple[float, ...]]],
) -> tuple[Store, ...]:
    """`used` has for each meter what each of them used and what that costs, `sizes` the days."""
    found = []
    for each in known:
        if each.kind not in _TOLD:
            continue
        told: dict[str, Any] = {}
        cost = 0.0
        for meter, field in _TOLD[each.kind].items():
            if each.id in used.get(meter, {}):
                told[field], own = used[meter][each.id]
                cost += own
            if field == "size":
                told["sizes"] = sizes.get(meter, {}).get(each.id, ())
        found.append(Store(**each.model_dump(), **told, cost=cost))
    return tuple(found)
