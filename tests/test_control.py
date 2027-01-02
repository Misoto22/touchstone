"""Machines, simulators and builds. Programs of macOS are replaced by others that answer alike."""

import json
import stat
import time

import pytest
from starlette.applications import Starlette
from starlette.testclient import TestClient

from touchstone import __version__
from touchstone.config import ConfigError
from touchstone.control import builds, machines, settings, vitals
from touchstone.control.jobs import Job, Jobs
from touchstone.control.routes import Control, routes
from touchstone.control.settings import Machine, Settings
from touchstone.control.shells import Shells
from touchstone.gate import Gate

SURVEY = """system\tUbuntu\t24.04\t6.8
cores\t16
memory\t10\t64
disk\tnonsense\t5
tool\tPython\t3.12.3
update\tbrew\tgit\t2.55\t2.56\t0
update\tapt\tcurl\t8.1\t8.2\t2
update\tsystem\tmacOS\t\t27.3.1\t1
container\tdb\trunning\tUp 3 days
gpu\tCard\t50\t2\t12\t35
"""


def settle(ask, patience=10):
    until = time.monotonic() + patience
    while not (found := ask()):
        assert time.monotonic() < until, "it never ended"
        time.sleep(0.02)
    return found


def test_a_survey_is_read_and_an_odd_line_costs_only_itself():
    state = machines.State(id="a", name="A", is_here=True, **machines.read(SURVEY))
    assert (state.version, state.cores, state.disk_total) == ("24.04", 16, 0)
    assert [(each.name, each.is_ours) for each in state.updates] == [
        ("curl", True),
        ("macOS", False),
        ("git", True),
    ]
    assert state.updates[0].is_security and state.updates[1].needs_restart
    assert state.containers[0].is_running and state.graphics.used == 0.5


def test_a_machine_is_told_what_it_lacks_beside_the_others():
    def one(id_, version):
        tool = machines.Tool(name="Python", version=version)
        return machines.State(id=id_, name=id_, is_here=True, tools=(tool,))

    old, new = machines.with_behind((one("a", "3.9.1"), one("b", "3.15.0")))
    assert (old.tools[0].behind, new.tools[0].behind) == ("3.15.0", "")


@pytest.fixture
def bin_(tmp_path, monkeypatch):
    """Programs that are found before the real ones."""
    place = tmp_path / "bin"
    place.mkdir()
    monkeypatch.setenv("PATH", f"{place}:/usr/bin:/bin")
    monkeypatch.setenv("XDG_STATE_HOME", str(tmp_path / "states"))

    def put(name, text):
        (place / name).write_text(f"#!/bin/sh\n{text}\n")
        (place / name).chmod(stat.S_IRWXU)

    return put


def test_the_survey_asks_this_machine_without_changing_it(bin_):
    found = machines.Machines({"here": Machine(name="Here")}, Jobs())
    # Slow ones are replaced; the rest is what this machine really says.
    for name in ("softwareupdate", "mas", "brew", "docker", "apt", "xcodebuild", "claude"):
        bin_(name, "exit 0")
    [state] = settle(lambda: [s for s in found.states() if s.read or s.problem], patience=60)
    assert not state.problem and state.system and state.cores and state.memory_total


def test_what_a_machine_says_first_is_told_before_it_has_said_everything(tmp_path):
    gate, jobs = tmp_path / "go on", Jobs()
    found = machines.Machines({"far": Machine(name="Far", host="far")}, jobs)
    tool = machines.Tool(name="Git", version="2.55")
    found._states["far"] = found._states["far"].model_copy(update={"tools": (tool,)})
    said = "system\\tUbuntu\\t24.04\\t6.8\\ncores\\t16\\nso far\\n"
    later = "tool\\tGit\\t2.56\\nend\\n"
    script = f"printf '{said}'; while [ ! -e '{gate}' ]; do sleep 0.05; done; printf '{later}'"
    found._shell = lambda id_, command: ["/bin/sh", "-c", script]
    [first] = settle(lambda: [s for s in found.states() if s.read])
    assert first.is_asking and (first.version, first.cores) == ("24.04", 16)
    assert first.tools[0].version == "2.55", "the earlier ones stay until there are newer"
    gate.touch()
    [last] = settle(lambda: [s for s in found.states() if not s.is_asking])
    assert last.tools[0].version == "2.56" and not last.problem


def test_after_a_restart_everything_is_there_at_once(tmp_path):
    settings_ = Settings(machines={"far": Machine(name="Far", host="far")})
    before = Control(settings_, tmp_path / "audit")
    before.machines._states["far"] = machines.State(
        id="far", name="Far", is_here=False, read="2027-01-01T00:00:00Z", **machines.read(SURVEY)
    )
    before.lately.write()
    kept = tmp_path / "lately" / "machines.json"
    assert stat.S_IMODE(kept.stat().st_mode) == 0o600
    [after] = Control(settings_, tmp_path / "audit").machines._states.values()
    assert after.updates and after.cores == 16 and after.read
    kept.write_text('{"far": {"cores": "many"}}')
    [afresh] = Control(settings_, tmp_path / "audit").machines._states.values()
    assert afresh.read is None, "what cannot be read is as good as nothing"


def test_a_look_at_this_machine_says_how_busy_it_is():
    watch = vitals.Watch(machines.Machines({"here": Machine(name="Here")}, Jobs()).shells())
    assert watch.look("here")
    pulse = watch.pulse("here")
    assert 0 <= pulse.now.processor <= 1 and 0 < pulse.now.memory < pulse.now.memory_total
    assert pulse.now.processes and len(pulse.past) == 1
    with pytest.raises(ConfigError):
        watch.pulse("there")


def test_sensors_are_read_where_a_machine_has_them():
    told = "GPU  47% @  338 MHz  | BW cpu 12 total 13 GB/s  | CPU 60°C (max 65) batt 35°C"
    vital = "processor\t0.5\nmemory\t1\t2\nbattery\todd\nend"
    felt = f"#3  E  31% @ 2256  | {told} thermal nominal fans 1862/2015"

    def shell(command):
        return ["/bin/echo", vital if "say end" in command else felt]

    watch = vitals.Watch({"mac": shell, "other": lambda command: ["/usr/bin/true"]})
    # Nobody waits for the sensors: the rest is told before they are read.
    assert watch.look("mac") and watch.pulse("mac").now.celsius is None
    assert watch.feel("mac") and watch.look("mac")
    assert not watch.feel("other")
    now = watch.pulse("mac").now
    assert (now.graphics, now.celsius, now.bandwidth) == (0.47, 60, 13)
    assert (now.thermal, now.fans, now.battery) == ("nominal", (1862, 2015), None)
    held = vitals.read("processor\t0.5\nmemory\t1\t2\nbattery\t80\theld\nend")
    assert (held.battery, held.charge) == (0.8, "held")
    linux = vitals.read("processor\t0.5\nmemory\t1\t2\ngraphics\t7\t35.2\t30.3\nend")
    assert (linux.graphics, linux.graphics_celsius, linux.watts) == (0.07, 35.2, 30.3)


def test_a_machine_that_is_silent_keeps_what_was_known():
    watch = vitals.Watch({"away": lambda command: ["/usr/bin/false"]})
    assert not watch.look("away")
    assert watch.pulse("away").problem and watch.pulse("away").now is None


SUDO = 'sudo() { [ "$3" = update ] || echo "$@"; }; '


def test_only_what_a_machine_named_can_be_updated_there(monkeypatch):
    jobs = Jobs()
    found = machines.Machines({"far": Machine(name="Far", host="far")}, jobs)
    found._states["far"] = machines.State(
        id="far", name="Far", is_here=False, **machines.read(SURVEY)
    )
    for source, name in (("system", ""), ("brew", "git; rm -rf ~"), ("other", "")):
        with pytest.raises(ConfigError):
            found.update("far", source, name)
    with pytest.raises(ConfigError, match="no such machine"):
        found.update("near", "apt")
    monkeypatch.setattr(found, "ask", lambda *_, **__: None)
    monkeypatch.setattr(found, "_shell", lambda _, command: ["/bin/sh", "-c", SUDO + command])
    job = found.update("far", "apt", "curl")
    settle(lambda: job.ok is not None)
    assert job.ok and job.lines[-1].endswith("--only-upgrade curl")


def test_ssh_gets_the_host_and_one_quoted_command():
    found = machines.Machines({"far": Machine(name="Far", host="me@far")}, Jobs())
    *_, mark, host, command = found._shell("far", "echo 'a b'")
    assert (mark, host) == ("--", "me@far") and command.startswith("/bin/sh -c ")
    with pytest.raises(ValueError):
        Machine(name="Bad", host="-oProxyCommand=x")


def test_the_machine_it_runs_on_is_not_restarted():
    found = machines.Machines({"here": Machine(name="Here")}, Jobs())
    with pytest.raises(ConfigError, match="runs Touchstone"):
        found.restart("here")


def test_a_job_says_how_it_goes_and_can_be_stopped():
    jobs = Jobs()
    slow = jobs.begin(Job("build", "App", "one"), lambda job: job.run(["sleep", "30"]))
    assert jobs.begin(Job("build", "App", "one"), lambda job: True) is None
    settle(lambda: slow._process)
    assert jobs.stop(slow.id)
    settle(lambda: slow.ok is not None)
    assert not slow.ok and slow.detail == "stopped" and not jobs.stop(slow.id)
    bad = jobs.begin(
        Job("build", "App", "one"), lambda job: job.run(["sh", "-c", "echo why; exit 3"])
    )
    settle(lambda: bad.ok is not None)
    assert not bad.ok and bad.detail == "why"


def test_settings_say_what_is_allowed(tmp_path, monkeypatch):
    monkeypatch.setenv("XDG_CONFIG_HOME", str(tmp_path))
    assert settings.load() == Settings()
    (tmp_path / "touchstone").mkdir()
    (tmp_path / "touchstone" / "machines.toml").write_text("simulator = true\n")
    with pytest.raises(ConfigError, match="simulator"):
        settings.load()


PROJECT = """name: Shop
targets:
  Shop:
    type: application
    supportedDestinations: [iOS, tvOS]
    sources: [Sources]
  Widget:
    type: app-extension
    platform: iOS
  Wall:
    type: application
    platform: tvOS
schemes:
  Shop: {}
"""
DEVICES = {
    "devices": {
        "com.apple.CoreSimulator.SimRuntime.iOS-27-3": [
            {
                "udid": "PHONE",
                "name": "Phone",
                "state": "Booted",
                "deviceTypeIdentifier": "com.apple.CoreSimulator.SimDeviceType.iPhone-17",
            }
        ],
        "com.apple.CoreSimulator.SimRuntime.tvOS-27-3": [
            {
                "udid": "TV",
                "name": "TV",
                "state": "Shutdown",
                "deviceTypeIdentifier": "com.apple.CoreSimulator.SimDeviceType.Apple-TV-4K",
            }
        ],
    }
}


@pytest.fixture
def control(tmp_path, bin_):
    app = tmp_path / "code" / "shop" / "apps" / "ios"
    app.mkdir(parents=True)
    (app / "project.yml").write_text(PROJECT)
    (app / "Shop.xcodeproj").mkdir()
    (tmp_path / "devices.json").write_text(json.dumps(DEVICES))
    log = tmp_path / "log"
    bin_(
        "xcrun",
        f'echo "$@" >> {log}; case "$2" in list) cat {tmp_path}/devices.json;;'
        ' listapps) echo "{}";; esac',
    )
    bin_("plutil", "echo '<plist version=\"1.0\"><dict/></plist>'")
    bin_("xcodegen", "exit 0")
    bin_(
        "xcodebuild",
        '[ "$1" = -version ] && exit 0\n'
        'while [ "$1" != -derivedDataPath ]; do shift; done\n'
        'app="$2/Build/Products/Debug-iphonesimulator/Shop.app"; mkdir -p "$app"\n'
        'printf \'<plist version="1.0"><dict><key>CFBundleIdentifier</key>'
        '<string>a.shop</string></dict></plist>\' > "$app/Info.plist"\n'
        "echo 'SwiftCompile normal arm64'; echo 'CodeSign Shop.app'",
    )
    made = Control(Settings(code=(tmp_path / "code",), simulators=True), tmp_path / "audit")
    made.log = log
    return made


@pytest.fixture
def client(control):
    app = Starlette(routes=routes(control, Gate((), local=True)))
    return TestClient(app, base_url="http://localhost")


def known(client):
    """What is told once both lists have come, which nobody is kept waiting for."""

    def ask():
        told = client.get("/v1/control").json()
        return told if told["apps"] and told["simulators"] else None

    return settle(ask)


def test_apps_are_found_with_what_they_run_on(client):
    told = known(client)
    assert [(each["name"], each["place"], each["platforms"]) for each in told["apps"]] == [
        ("Shop", "shop/apps/ios", ["iOS", "tvOS"]),
        ("Wall", "shop/apps/ios", ["tvOS"]),
    ]
    assert [(each["name"], each["is_on"]) for each in told["simulators"]] == [
        ("Phone", True),
        ("TV", False),
    ]
    # What is switched on there, so that the app can say why a page is empty.
    assert told["version"] == __version__
    assert told["reach"]["simulators"] and not told["reach"]["sessions"]


def test_an_app_is_built_installed_and_opened(client, control):
    [app, wall] = known(client)["apps"]
    wrong = client.post("/v1/control/builds", json={"app": wall["id"], "simulator": "PHONE"})
    assert wrong.status_code == 422
    begun = client.post("/v1/control/builds", json={"app": app["id"], "simulator": "PHONE"})
    assert begun.status_code == 202
    job = settle(
        lambda: next((j for j in client.get("/v1/control").json()["jobs"] if j["finished"]), None)
    )
    assert job["ok"] and job["share"] == 1
    said = control.log.read_text()
    assert "simctl install PHONE" in said and "simctl launch PHONE a.shop" in said
    assert ("build", True) in {
        (row["action"], bool(row["allowed"])) for row in control._audit.entries()
    }


def test_why_a_build_failed_is_told_though_it_stands_on_the_next_line(client, bin_):
    bin_("xcodebuild", "echo 'xcodebuild: error: No packages:'; echo '  no version fits'; exit 74")
    app = known(client)["apps"][0]
    client.post("/v1/control/builds", json={"app": app["id"], "simulator": "PHONE"})
    job = settle(
        lambda: next((j for j in client.get("/v1/control").json()["jobs"] if j["finished"]), None)
    )
    assert not job["ok"] and job["detail"] == "no version fits"


def test_a_simulator_only_does_what_it_can(client, control):
    at = "/v1/control/simulators"
    assert client.post(f"{at}/PHONE/stop", json={}).status_code == 204
    assert "simctl shutdown PHONE" in control.log.read_text()
    for udid, action, sent in [
        ("TV", "touch", {"path": [[0.5, 0.5, 0]]}),
        ("PHONE", "press", {"button": "select"}),
        ("PHONE", "visit", {"url": "no link"}),
        ("PHONE", "open", {"app": "not.there"}),
        ("PHONE", "explode", {}),
        ("NOBODY", "stop", {}),
    ]:
        assert client.post(f"{at}/{udid}/{action}", json=sent).status_code == 422, action
    assert client.get(f"{at}/TV/picture").status_code == 422
    assert client.post(f"{at}/PHONE/stop", content="{}").status_code == 415


def test_the_real_device_is_drawn_once_and_told_when_it_is_there(client, control, bin_, tmp_path):
    made = tmp_path / "drawn"
    (tmp_path / "devices.json").write_text(
        json.dumps(
            DEVICES
            | {
                "devicetypes": [
                    {"identifier": each, "bundlePath": f"/types/{each.rpartition('.')[2]}"}
                    for each in (
                        "com.apple.CoreSimulator.SimDeviceType.iPhone-17",
                        "com.apple.CoreSimulator.SimDeviceType.Apple-TV-4K",
                    )
                ]
            }
        )
    )
    # What is built here draws phones only, and says where the screen is.
    where = '{"ratio":0.5,"x":0.1,"y":0.02,"width":0.8,"height":0.96,"round":0.13}'
    drawer = tmp_path / "drawer"
    drawer.write_text(
        f'#!/bin/sh\necho "$1" >> {made}\n'
        f'case "$1" in *iPhone*) printf PNG > "$2"; echo \'{where}\';; *) exit 1;; esac\n'
    )
    drawer.chmod(0o755)
    bin_("xcodebuild", "echo 'Xcode 27'")
    bin_(
        "xcrun",
        f'if [ "$1" = swiftc ]; then while [ "$1" != -o ]; do shift; done; cp {drawer} "$2"; '
        f"else cat {tmp_path}/devices.json; fi",
    )

    def told():
        phone, tv = client.get("/v1/control").json()["simulators"] or ({}, {})
        control.simulators.known.forget()
        return (phone["shell"], tv) if phone.get("shell") else None

    shell, tv = settle(told)
    assert (shell["ratio"], shell["width"], shell["round"]) == (0.5, 0.8, 0.13)
    assert tv["shell"] is None
    at = f"/v1/control/shells/{shell['model']}"
    assert client.get(at, params={"mark": shell["mark"]}).content == b"PNG"
    assert client.get("/v1/control/shells/..%2Fshell").status_code in (404, 422)
    assert client.get("/v1/control/shells/other").status_code == 422
    # A second service finds them there.
    again = Shells()
    found = settle(lambda: again.of("com.apple.CoreSimulator.SimDeviceType.iPhone-17"))
    assert found.mark == shell["mark"] and made.read_text().count("iPhone") == 1


def test_nothing_is_controlled_without_settings(tmp_path):
    bare = Control(Settings(), tmp_path / "audit")
    client = TestClient(
        Starlette(routes=routes(bare, Gate((), local=True))), base_url="http://localhost"
    )
    told = client.get("/v1/control").json()
    assert (told["machines"], told["simulators"], told["apps"]) == ([], [], [])
    assert client.get("/v1/control/systems").status_code == 422


def test_projects_of_xcode_itself_are_read_too(tmp_path):
    project = tmp_path / "Old.xcodeproj"
    project.mkdir()
    (project / "project.pbxproj").write_text(
        "\t\tAB = {\n\t\t\tisa = PBXNativeTarget;\n\t\t\tname = Old;\n\t\t\tproductType ="
        ' "com.apple.product-type.application";\n\t\t};\n SDKROOT = iphoneos;\n'
    )
    assert list(builds._schemes(tmp_path)) == [("Old", ("iOS",))]
