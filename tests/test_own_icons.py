"""Icons that the owner chose, over HTTP."""

import pytest
from starlette.applications import Starlette
from starlette.testclient import TestClient

from touchstone import own_icons
from touchstone.control.routes import Control
from touchstone.control.settings import Settings
from touchstone.gate import Gate
from touchstone.icons import PNG

FILE = {"content-type": "application/octet-stream"}


def picture(width=512, height=512, rest=b"one"):
    sides = width.to_bytes(4) + height.to_bytes(4)
    return PNG + b"\x00\x00\x00\rIHDR" + sides + rest


@pytest.fixture
def client(tmp_path, monkeypatch):
    monkeypatch.setenv("XDG_STATE_HOME", str(tmp_path / "states"))
    control = Control(Settings(), tmp_path / "control.sqlite")
    gate = Gate(("me@example.com",), local=True)
    return TestClient(Starlette(routes=own_icons.routes(control, gate)))


def told(client):
    return client.get("/v1/icons").json()["icons"]


def test_an_icon_is_chosen_changed_and_taken_back(client):
    assert told(client) == {} and client.get("/v1/icons/Lantern").status_code == 404
    assert client.put("/v1/icons/Lantern", content=picture(), headers=FILE).status_code == 204
    # However the folder is written on another machine.
    found = client.get("/v1/icons/lantern")
    assert (found.content, found.headers["content-type"]) == (picture(), "image/png")
    before = told(client)["lantern"]
    client.put("/v1/icons/lantern", content=picture(rest=b"two"), headers=FILE)
    assert list(told(client)) == ["lantern"] and told(client)["lantern"] != before
    for _ in range(2):
        assert client.request("DELETE", "/v1/icons/Lantern", json={}).status_code == 204
    assert told(client) == {}


@pytest.mark.parametrize("name", ["../../out", "..", "a/b", "灯笼 2"])
def test_every_name_stays_in_the_folder(client, tmp_path, name):
    icons = own_icons.OwnIcons()
    icons.put(name, picture())
    assert list(icons.all()) == [name]
    assert [each.parent.name for each in tmp_path.rglob("*.png")] == ["icons"]


@pytest.mark.parametrize(
    "content", [b"", b"<svg/>", PNG, picture(height=300), picture(2048, 2048), picture(0, 0)]
)
def test_only_a_small_square_png_is_taken(client, content):
    assert client.put("/v1/icons/lantern", content=content, headers=FILE).status_code == 422
    assert told(client) == {}


def test_a_name_that_no_file_can_have_is_refused(client):
    for name in ("x" * 61, "灯" * 40, "%20"):
        found = client.put(f"/v1/icons/{name}", content=picture(), headers=FILE)
        assert found.status_code == 422


def test_a_stranger_chooses_nothing(client):
    stranger = FILE | {"tailscale-user-login": "x@example.com"}
    assert client.put("/v1/icons/a", content=picture(), headers=stranger).status_code == 403
    assert client.put("/v1/icons/a", content=picture()).status_code == 415
