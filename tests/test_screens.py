"""The screen of a Mac, with a stand-in for the small app that sees and touches it."""

import json
import socket
import threading

import pytest
from starlette.applications import Starlette
from starlette.testclient import TestClient
from starlette.websockets import WebSocketDisconnect

from touchstone.control.routes import Control, routes
from touchstone.control.screens import ScreenError, Screens
from touchstone.control.settings import Machine, Settings
from touchstone.gate import Gate

STATE = {"sees": True, "touches": False, "isLocked": False, "front": "Finder", "screens": []}
AT = "/v1/control/machines/studio/screen"


def piece(content: bytes) -> bytes:
    return len(content).to_bytes(4) + content


@pytest.fixture
def door(monkeypatch):
    """Says how the screen is, and then answers each wish with what the test wants."""
    asked, answers = [], {"watch": piece(b"pset") + piece(b"k\0\0\0\1picture")}
    server = socket.create_server(("127.0.0.1", 0))

    def serve():
        while True:
            try:
                connection, _ = server.accept()
            except OSError:
                return
            with connection, connection.makefile("rb") as lines:
                for line in lines:
                    asked.append(json.loads(line))
                    if asked[-1]["act"] == "state":
                        connection.sendall(piece(b"s" + json.dumps(STATE).encode()))
                    connection.sendall(answers.get(asked[-1]["act"], b""))

    threading.Thread(target=serve, daemon=True).start()
    monkeypatch.setattr(Screens, "_begin", lambda *_: (server.getsockname()[1], "secret"))
    yield asked, answers
    server.close()


def looking(tmp_path, **settings):
    machines = {"studio": Machine(name="Studio")}
    control = Control(Settings(machines=machines, **settings), tmp_path / "audit")
    app = Starlette(routes=routes(control, Gate((), local=True)))
    return TestClient(app, base_url="http://localhost"), control


def test_the_screen_is_shown_and_used(tmp_path, door):
    client, control = looking(tmp_path, screens=True)
    asked, answers = door
    answers["press"] = piece(b"-locked")
    with client.websocket_connect(AT) as line:
        state = line.receive_json()
        assert (state["sees"], state["touches"], state["is_locked"]) == (True, False, False)
        line.send_json({"act": "watch", "screen": 7, "width": 2000})
        assert line.receive_bytes() == b"pset"
        assert line.receive_bytes() == b"k\0\0\0\1picture"
        line.send_json({"act": "seen", "number": 1})
        line.send_json({"act": "click", "at": [0.5, 0.25], "side": "right"})
        finger = {"act": "scroll", "by": [0, 0.1], "phase": "ended", "speed": [0, 3.5]}
        line.send_json(finger)
        line.send_json({"act": "open", "app": "chatgpt"})
        line.send_json({"act": "type", "text": "a secret"})
        line.send_json({"act": "press", "button": "space", "with": ["control"]})
        refused = line.receive_json()
    assert refused["refused"] == "locked" and refused["problem"] == "the Mac is locked"
    acts = {each["act"]: each for each in asked}
    assert asked[0]["key"] == "secret"
    assert (acts["watch"]["screen"], acts["watch"]["width"]) == (7, 2000)
    assert {name: acts["scroll"][name] for name in finger} == finger
    assert acts["click"]["at"] == [0.5, 0.25] and acts["click"]["side"] == "right"
    assert acts["open"]["app"] == "com.openai.codex" and acts["press"]["with"] == ["control"]
    kept = [str(tuple(each)) for each in control._audit.entries()]
    assert len(kept) == 2 and "a secret" not in "".join(kept)


def test_what_it_does_not_know_goes_no_further(tmp_path, door):
    client, _ = looking(tmp_path, screens=True)
    door[1]["press"] = piece(b"-unknown")
    with client.websocket_connect(AT) as line:
        line.receive_json()
        for wish in (
            {"act": "open"},
            {"act": "open", "app": "com.apple.Terminal"},
            {"act": "click", "at": [2, 0]},
            {"act": "run"},
            {"act": "state", "key": "mine"},
        ):
            line.send_json(wish)
        line.send_json({"act": "press", "button": "tab"})
        line.receive_json()
    assert [each["act"] for each in door[0]] == ["state", "press"]


def test_why_there_is_no_screen_is_said(tmp_path, monkeypatch):
    def begin(*_):
        raise ScreenError(202, "only the screen of a Mac can be shown")

    monkeypatch.setattr(Screens, "_begin", begin)
    client, _ = looking(tmp_path, screens=True)
    with client.websocket_connect(AT) as line:
        assert line.receive_json() == {
            "problem": "only the screen of a Mac can be shown",
            "code": 202,
        }


@pytest.mark.parametrize("what", ["screen", "terminal"])
def test_it_opens_only_where_its_owner_lets_it(tmp_path, door, what):
    def is_shut(client, machine="studio", **more):
        with (
            pytest.raises(WebSocketDisconnect),
            client.websocket_connect(f"/v1/control/machines/{machine}/{what}", **more),
        ):
            pass
        return True

    assert is_shut(looking(tmp_path)[0])
    client, _ = looking(tmp_path, screens=True, terminals=True)
    assert is_shut(client, "nowhere")
    assert is_shut(client, headers={"origin": "https://somewhere.example"})
    assert is_shut(client, headers={"tailscale-user-login": "somebody@else.example"})
    assert not door[0]
