"""A new owner's way from an installed program to a phone that shows it.

The programs of others are stood in for. The service is the real one, started by what was written
for the system to start, and asked through a stand-in for Tailscale that says who asks.
"""

import http.server
import json
import os
import plistlib
import signal
import socket
import sys
import threading
import urllib.error
import urllib.request

import pytest
import segno

from touchstone import lasting, service, setup, tailnet
from touchstone.command import Result
from touchstone.config import ConfigError
from touchstone.control.settings import load
from touchstone.gate import LOGIN
from touchstone.machine import states_directory
from touchstone.setup import Person

OWNER = "owner@example.com"
_STATUS = {
    "BackendState": "Running",
    "CertDomains": ["studio.example.ts.net"],
    "Self": {"DNSName": "studio.example.ts.net.", "OS": "macOS", "Online": True, "UserID": 1},
    "User": {"1": {"LoginName": OWNER}},
    "Peer": {
        "a": {"DNSName": "workshop.example.ts.net.", "OS": "linux", "Online": True},
        "b": {"DNSName": "closed.example.ts.net.", "OS": "linux", "Online": True},
        "c": {"DNSName": "phone.example.ts.net.", "OS": "iOS", "Online": True},
        "d": {"DNSName": "exit.example.ts.net.", "OS": "", "Online": True},
    },
}
_TAILSCALE = """
import json, pathlib, sys
home = pathlib.Path({home!r}); kept = home / "shares.json"
words = sys.argv[1:]
if words[0] == "status":
    print((home / "status.json").read_text())
elif words[:2] == ["serve", "status"]:
    print(kept.read_text() if kept.exists() else "{{}}")
elif words[0] == "serve":
    web = json.loads(kept.read_text())["Web"] if kept.exists() else {{}}
    door = words[2].partition("=")[2]
    target = {{"Proxy": "http://127.0.0.1:" + words[3]}}
    web["studio.example.ts.net:" + door] = {{"Handlers": {{"/": target}}}}
    kept.write_text(json.dumps({{"Web": web}}))
"""
#: Starts what it is given, as launchd and systemd do.
_STARTER = """
import pathlib, plistlib, shlex, subprocess, sys
words = sys.argv[1:]
if words[0] == "bootstrap":
    command = plistlib.loads(pathlib.Path(words[2]).read_bytes())["ProgramArguments"]
elif "enable" in words:
    place = pathlib.Path({home!r}) / ".config/systemd/user" / (words[-1] + ".service")
    line = next(each for each in place.read_text().splitlines() if each.startswith("ExecStart="))
    command = shlex.split(line.partition("=")[2])
else:
    # Nothing older is there.
    sys.exit(words[0] == "print")
log = open(pathlib.Path({home!r}) / "service.log", "w")
child = subprocess.Popen(command, stdout=log, stderr=log, start_new_session=True)
(pathlib.Path({home!r}) / "pid").write_text(str(child.pid))
"""
_SSH = "import sys; sys.exit(0 if 'workshop' in sys.argv else 255)"


@pytest.fixture
def home(tmp_path, monkeypatch):
    """A new machine with everything installed and signed in, and nothing of ours set up."""
    programs = tmp_path / "bin"
    programs.mkdir()
    places = {"home": str(tmp_path)}
    written = {
        "tailscale": _TAILSCALE.format(**places),
        "launchctl": _STARTER.format(**places),
        "systemctl": _STARTER.format(**places),
        "ssh": _SSH,
        "gh": "import sys; print('owner' if 'user' in sys.argv else '')",
        "claude": "",
        "loginctl": "",
    }
    for name, text in written.items():
        (programs / name).write_text(f"#!{sys.executable}\n{text}")
        (programs / name).chmod(0o755)
    (tmp_path / "status.json").write_text(json.dumps(_STATUS))
    (tmp_path / "code").mkdir()
    monkeypatch.setenv("HOME", str(tmp_path))
    monkeypatch.setenv("PATH", f"{programs}:/usr/bin:/bin")
    monkeypatch.delenv("XDG_CONFIG_HOME", raising=False)
    monkeypatch.delenv("XDG_STATE_HOME", raising=False)
    monkeypatch.setattr(tailnet, "_APP", tmp_path / "no such app")
    monkeypatch.setattr(setup.time, "sleep", lambda _: threading.Event().wait(0.05))
    yield tmp_path
    if (tmp_path / "pid").exists():
        os.killpg(int((tmp_path / "pid").read_text()), signal.SIGTERM)


@pytest.fixture
def port():
    with socket.socket() as free:
        free.bind(("127.0.0.1", 0))
        return free.getsockname()[1]


@pytest.fixture
def carried(port, monkeypatch):
    """Carries requests to the service and adds who asks, as `tailscale serve` does."""

    class Carrier(http.server.BaseHTTPRequestHandler):
        login = OWNER

        def do_GET(self):
            asked = urllib.request.Request(
                f"http://127.0.0.1:{port}{self.path}", headers={LOGIN: self.login}
            )
            try:
                with urllib.request.urlopen(asked) as answer:
                    code, body = answer.status, answer.read()
            except urllib.error.HTTPError as error:
                code, body = error.code, error.read()
            self.send_response(code)
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *_):
            pass

    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Carrier)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    monkeypatch.setattr(tailnet, "_address", lambda _: f"http://127.0.0.1:{server.server_port}")
    yield Carrier
    server.shutdown()


def _person(answers=None, may_change=True):
    said = []

    def ask(question, usual):
        said.append(question)
        return next((a for part, a in (answers or {}).items() if part in question), usual)

    return said, Person(tell=said.append, ask=ask, may_change=may_change)


def test_from_nothing_to_a_code_for_the_phone(home, port, carried):
    said, person = _person({"simulators": "n"})
    assert setup.go_through(person, port=port) == 0, "\n".join(said)
    told = "\n".join(said)
    assert "▀" in told and "Ready" in told
    # What was written is what the service reads. The machine that SSH cannot reach is left out.
    machines = load()
    assert list(machines.machines) == ["studio", "workshop"] and machines.sessions
    assert machines.machines["workshop"].host == "workshop" and not machines.simulators
    assert [str(each) for each in machines.code] == ["~/code"] or machines.code == (home / "code",)
    # A second time there is nothing left to ask.
    again, person = _person()
    assert setup.go_through(person, port=port) == 0
    assert not [each for each in again if each.endswith("[Y/n]")]


def test_an_older_service_is_written_anew_with_what_it_was_given(home, monkeypatch, tmp_path):
    begun = []
    monkeypatch.setattr(service.sys, "platform", "darwin")
    monkeypatch.setattr(
        service, "_tell", lambda command: begun.append(command) or Result(1, "", "")
    )
    log = tmp_path / "serve.log"
    place = home / "Library/LaunchAgents/touchstone.serve.plist"
    place.parent.mkdir(parents=True)
    written = plistlib.loads(service.describe("serve", ["serve", "--all"], log).encode())
    written |= {"KeepAlive": {"Crashed": True}, "ProgramArguments": written["ProgramArguments"][2:]}
    place.write_bytes(plistlib.dumps(written))
    assert not service.is_current("serve")
    with pytest.raises(ConfigError):
        service.renew("serve", log)
    assert service.is_current("serve") and begun[1][:2] == ["launchctl", "print"]
    assert plistlib.loads(place.read_bytes())["ProgramArguments"][-2:] == ["serve", "--all"]


@pytest.mark.parametrize("platform", ["darwin", "linux"])
def test_what_holds_the_port_is_used_once_it_is_there(home, monkeypatch, tmp_path, platform):
    monkeypatch.setattr(service.sys, "platform", platform)
    monkeypatch.setattr(service, "_tell", lambda command: Result(0, "", ""))
    monkeypatch.setattr(service, "_LEAVING", 0)
    place = service._place("serve")
    place.parent.mkdir(parents=True)
    log, arguments = tmp_path / "serve.log", ["serve", "--all", "--port", "8642"]
    place.write_text(service.describe("serve", arguments, log))
    assert service.is_current("serve")
    front = states_directory() / "bin" / "touchstone-front"
    front.parent.mkdir(parents=True)
    front.touch()
    assert not service.is_current("serve")
    place.write_text(service.describe("serve", arguments, log))
    assert service.is_current("serve") and str(front) in place.read_text()
    assert service.arguments("serve") == arguments
    assert str(front) not in service.describe("watch", ["watch"], log)


@pytest.mark.parametrize("starts", [True, False])
def test_docker_is_made_to_come_back_with_the_machine(home, monkeypatch, starts):
    monkeypatch.setattr(lasting.sys, "platform", "darwin")
    kept = home / "Library/LaunchAgents/sh.brew.colima.plist"
    brew = (
        f"import pathlib; p = pathlib.Path({str(kept)!r}); p.parent.mkdir(parents=True); p.touch()"
    )
    for name, text in {"docker": "", "colima": "", "brew": brew}.items():
        (home / "bin" / name).write_text(f"#!{sys.executable}\n{text}")
        (home / "bin" / name).chmod(0o755)
    _, person = _person({"Docker": "y" if starts else "n"})
    assert setup._docker(person).state == ("done" if starts else "optional")
    assert lasting.docker_returns() is starts
    assert setup._docker(_person(may_change=False)[1]).state == ("ok" if starts else "optional")


def test_what_keeps_a_machine_there_is_told(home, port, carried, monkeypatch):
    found = {each.name: each for each in lasting.conditions()}
    assert found["service"].state == "missing" and found["service"].command == "touchstone setup"
    assert found["tailscale"].state == "ok" and "agents" not in found
    _, person = _person({"simulators": "n"})
    assert setup.go_through(person, port=port) == 0
    with urllib.request.urlopen(f"{tailnet.shared(port)}/v1/control/lasting") as answer:
        told = {each["name"]: each["state"] for each in json.load(answer)["conditions"]}
    assert told["service"] == told["tailscale"] == "ok"


def test_somebody_with_another_login_gets_nothing(home, port, carried):
    said, person = _person()
    assert setup.go_through(person, port=port) == 0, "\n".join(said)
    carried.login = "stranger@example.com"
    said, person = _person()
    assert setup.go_through(person, port=port) == 1
    assert "does not know your login" in said[-1]


@pytest.mark.parametrize(
    ("change", "says"),
    [
        ({"BackendState": "NeedsLogin"}, "sign in"),
        ({"CertDomains": None}, "admin/dns"),
    ],
)
def test_it_says_what_is_missing_and_changes_nothing(home, port, change, says):
    (home / "status.json").write_text(json.dumps(_STATUS | change))
    said, person = _person()
    assert setup.go_through(person, port=port) == 1
    assert says in said[-1] and not (home / ".config").exists()


def test_without_a_person_nothing_is_changed(home, port):
    said, person = _person(may_change=False)
    assert setup.go_through(person, port=port) == 1
    assert "keep this running" in said[-1]
    assert not (home / ".config").exists() and not (home / "Library").exists()


def test_what_is_shared_already_stays(home):
    other = {"Handlers": {"/": {"Proxy": "http://127.0.0.1:3000"}}}
    (home / "shares.json").write_text(json.dumps({"Web": {"studio.example.ts.net:443": other}}))
    assert tailnet.share(8642) == "https://studio.example.ts.net:8443"
    assert tailnet.shared(3000) == "https://studio.example.ts.net"


def test_the_code_for_the_camera_is_whole():
    drawn = {half: pair for pair, half in setup._HALVES.items()}
    rows = []
    for line in setup.code("https://studio.example.ts.net").splitlines():
        pairs = [drawn[each] for each in line if each in drawn]
        rows += [[upper for upper, _ in pairs], [lower for _, lower in pairs]]
    made = segno.make(setup.link("https://studio.example.ts.net"), error="l")
    assert rows[: made.symbol_size(border=2)[1]] == [
        list(row) for row in made.matrix_iter(border=2)
    ]


def test_the_code_opens_the_app_with_the_address():
    assert (
        setup.link("https://studio.example.ts.net")
        == "touchstone://connect?to=https%3A%2F%2Fstudio.example.ts.net"
    )
