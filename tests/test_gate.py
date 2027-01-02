"""What goes over the network to the phone, which may be far away."""

import threading
import time

from starlette.applications import Starlette
from starlette.responses import Response
from starlette.routing import Route
from starlette.testclient import TestClient

from touchstone.gate import AT, PARTS, Gate


def test_an_answer_that_has_not_changed_is_not_sent_again():
    told = {"projects": ["one"]}
    app = Starlette(routes=[Route("/", Gate((), local=True).read(lambda _: told))])
    client = TestClient(app)
    first = client.get("/")
    assert first.json()["projects"] == ["one"] and first.headers[AT] == first.json()["at"]
    have = {"If-None-Match": first.headers["ETag"]}
    again = client.get("/", headers=have)
    assert (again.status_code, again.content) == (304, b"") and again.headers[AT]
    told["projects"] = ["one", "two"]
    assert client.get("/", headers=have).json()["projects"] == ["one", "two"]


def test_who_has_the_answer_can_wait_for_the_next_one():
    told = {"count": 1}
    client = TestClient(Starlette(routes=[Route("/", Gate((), local=True).read(lambda _: told))]))
    tag = client.get("/").headers["ETag"]
    began = time.monotonic()
    same = client.get("/", headers={"If-None-Match": tag, "Prefer": "wait=1"})
    assert same.status_code == 304 and time.monotonic() - began >= 1
    assert same.headers["Preference-Applied"] == "wait=1"
    threading.Timer(0.4, lambda: told.update(count=2)).start()
    began = time.monotonic()
    new = client.get("/", headers={"If-None-Match": tag, "Prefer": "wait=30"})
    assert new.json()["count"] == 2 and time.monotonic() - began < 5


def test_all_who_wait_share_one_look_until_something_is_changed():
    asked, told = [], {"count": 1}

    def answer(_):
        asked.append(1)
        return dict(told)

    def change(_, body, by):
        told["count"] += 1
        return Response(status_code=204)

    gate = Gate((), local=True)
    routes = [
        Route("/", gate.read(answer)),
        Route("/more", gate.writing(change), methods=["POST"]),
    ]
    client = TestClient(Starlette(routes=routes))
    tag = client.get("/").headers["ETag"]
    asked.clear()
    have, found = {"If-None-Match": tag, "Prefer": "wait=1"}, []
    waiting = [
        threading.Thread(target=lambda: found.append(client.get("/", headers=have).status_code))
        for _ in range(8)
    ]
    for each in waiting:
        each.start()
    for each in waiting:
        each.join()
    assert found == [304] * 8 and len(asked) < 12, "as many as one would need, not eight times that"
    client.post("/more", content="{}", headers={"Content-Type": "application/json"})
    assert client.get("/", headers=have).json()["count"] == 2, "what was changed is told at once"


def test_of_a_list_only_what_is_new_is_sent():
    things = [{"name": "a", "size": 1, "seen": 1}, {"name": "b", "size": 1, "seen": 1}]
    read = Gate((), local=True).read(
        lambda _: {"things": things}, parts="things", passing=lambda each: each | {"seen": 0}
    )
    client = TestClient(Starlette(routes=[Route("/", read)]))
    tag = client.get("/").headers["ETag"]
    have = {"If-None-Match": tag, PARTS: "1"}
    things[0] = things[0] | {"seen": 2}
    assert client.get("/", headers=have).status_code == 304, "that it was seen is no news"
    things[:] = [{"name": "c", "size": 3, "seen": 2}, things[1] | {"size": 2}]
    new = client.get("/", headers=have).json()
    assert [each["name"] for each in new["things"]] == ["c", "b"] and new["order"] == ["c", "b"]
    things.append({"name": "d", "size": 1, "seen": 2})
    # One that cannot put it together gets everything, and so does one with an unknown answer.
    assert "order" not in client.get("/", headers={"If-None-Match": tag}).json()
    assert "order" not in client.get("/", headers=have | {"If-None-Match": '"x"'}).json()
