"""Speech that becomes words while it is spoken, with a stand-in for the model."""

import array
import math
import sys

import pytest
from starlette.applications import Starlette
from starlette.testclient import TestClient
from starlette.websockets import WebSocketDisconnect

from touchstone.control import hearing
from touchstone.control.hearing import RATE, Dictation, Ear, joined
from touchstone.control.routes import Control, routes
from touchstone.control.settings import Settings, Speech
from touchstone.gate import LOGIN, Gate

#: It hears one word for each second of sound.
WORKER = """
import base64, json, sys
print(json.dumps({"is_ready": True}), flush=True)
for line in sys.stdin:
    asked = json.loads(line)
    words = ["one"] * round(len(base64.b64decode(asked["sound"])) / 32000)
    print(json.dumps({"text": " ".join(words) + "."}), flush=True)
"""


def tone(seconds: float, loud: int = 8000) -> bytes:
    wave = (int(loud * math.sin(at / 6)) for at in range(int(seconds * RATE)))
    return array.array("h", wave).tobytes()


def quiet(seconds: float) -> bytes:
    return bytes(int(seconds * RATE) * 2)


def seconds(sound: bytes) -> str:
    return f"{len(sound) / 2 / RATE:.0f}."


def test_words_change_until_they_settle_at_a_pause():
    said = Dictation(seconds)
    said.add(tone(3))
    said.look()
    assert (said.settled, said.live) == ("", "3")
    said.add(tone(3) + quiet(0.6) + tone(3))
    said.look()
    assert (said.settled, said.live) == ("6.", "3")
    said.end()
    assert (said.text, said.live) == ("6. 3.", "")


def test_speech_without_a_pause_settles_at_last():
    said = Dictation(seconds)
    said.add(tone(12))
    said.look()
    assert said.settled == ""
    said.add(tone(9))
    said.look()
    assert said.settled


def test_nothing_is_heard_in_silence():
    said = Dictation(lambda _: pytest.fail("a model would make words up"))
    said.add(quiet(2))
    said.look()
    said.end()
    assert said.text == ""


@pytest.mark.parametrize(
    ("before", "after", "whole"),
    [
        ("打开", "main", "打开main"),
        ("open it.", "Then", "open it. Then"),
        ("合并到 main", "然后", "合并到 main然后"),
        ("", "a", "a"),
    ],
)
def test_pieces_are_joined_as_each_language_does(before, after, whole):
    assert joined(before, after) == whole


@pytest.fixture
def line(tmp_path, monkeypatch):
    monkeypatch.setattr(hearing, "_program", lambda: WORKER)
    settings = Settings(dictation=Speech(python=sys.executable, model="m"))
    control = Control(settings, tmp_path / "control.sqlite")
    gate = Gate(("a@b.c",), local=False)
    yield TestClient(Starlette(routes=routes(control, gate)))
    control.ear.close()


def test_the_app_speaks_and_gets_the_words_back_meanwhile(line):
    with line.websocket_connect("/v1/dictation", headers={LOGIN: "A@b.c"}) as open_:
        assert open_.receive_json()["is_ready"]
        open_.send_bytes(tone(2))
        assert open_.receive_json() == {"settled": "", "live": "one one"}
        open_.send_text("pause")
        assert open_.receive_json() == {"settled": "one one.", "live": "", "is_settled": True}
        open_.send_bytes(tone(1))
        assert open_.receive_json()["live"] == "one"
        open_.send_text("end")
        assert open_.receive_json()["settled"] == "one one. one."


@pytest.mark.parametrize(
    "headers", [{}, {LOGIN: "x@y.z"}, {LOGIN: "a@b.c", "origin": "https://elsewhere.example"}]
)
def test_nobody_else_may_speak(line, headers):
    with (
        pytest.raises(WebSocketDisconnect),
        line.websocket_connect("/v1/dictation", headers=headers),
    ):
        pass


def test_a_model_that_does_not_start_is_told(tmp_path):
    with pytest.raises(hearing.ConfigError, match="does not start"):
        Ear("/usr/bin/false", str(tmp_path)).wake()
