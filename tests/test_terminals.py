"""A terminal on this machine, in a shell that really runs."""

import json
import os
import re
import signal
import time

import pytest
from starlette.applications import Starlette
from starlette.testclient import TestClient

from touchstone.control import routes as control_routes
from touchstone.control.routes import Control, routes
from touchstone.control.settings import Machine, Settings
from touchstone.gate import Gate

AT = "/v1/control/machines/studio/terminal"


@pytest.fixture
def client(tmp_path, monkeypatch):
    # The shell alone: `tmux` would outlive the test.
    monkeypatch.setattr(control_routes, "COMMAND", "PS1='> ' exec /bin/sh")
    settings = Settings(terminals=True, machines={"studio": Machine(name="Studio")})
    app = Starlette(routes=routes(Control(settings, tmp_path / "audit"), Gate((), local=True)))
    return TestClient(app, base_url="http://localhost")


def until(line, wanted: bytes) -> bytes:
    seen = b""
    while wanted not in seen:
        seen += line.receive_bytes()
    return seen


def test_what_is_typed_runs_and_what_is_printed_comes_back(client):
    with client.websocket_connect(AT, params={"size": '{"columns": 91, "rows": 33}'}) as line:
        line.send_bytes("echo 你好 $((40 + 2)); stty size\n".encode())
        assert "你好 42".encode() in until(line, b"33 91")
        line.send_text('{"columns": 50, "rows": 20}')
        line.send_bytes(b"stty size\n")
        until(line, b"20 50")
        line.send_text("not a size")
        line.send_bytes(b"exit 3\n")
        while "bytes" in (last := line.receive()):
            pass
        assert json.loads(last["text"]) == {"ended": 3}


@pytest.fixture
def in_the_background():
    """As a service is that was begun with `nohup` or `&`."""
    before = {each: signal.signal(each, signal.SIG_IGN) for each in (signal.SIGINT, signal.SIGHUP)}
    yield
    for each, was in before.items():
        signal.signal(each, was)


def test_a_key_can_stop_what_runs(client, in_the_background):
    with client.websocket_connect(AT) as line:
        # Said by what is to be stopped, so that the key finds it there.
        line.send_bytes(b"sh -c 'echo begun; exec sleep 60'\n")
        until(line, b"begun\r\n")
        line.send_bytes(b"\x03")
        # A shell may throw away what is typed before it asks again.
        until(line, b"> ")
        line.send_bytes(b"echo $((1 + 1))2\n")
        until(line, b"22\r\n")


def test_the_shell_ends_with_the_line(client, in_the_background):
    with client.websocket_connect(AT) as line:
        line.send_bytes(b"echo pid=$$=\n")
        seen = b""
        while not (said := re.search(rb"pid=(\d+)=", seen)):
            seen += line.receive_bytes()
        pid = int(said[1])
    for _ in range(100):
        try:
            os.kill(pid, 0)
        except ProcessLookupError:
            return
        time.sleep(0.05)
    pytest.fail("the shell is still there")
