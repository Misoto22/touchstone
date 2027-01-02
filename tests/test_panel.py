"""The settings of this machine as the app on it reads and changes them."""

import plistlib
import tomllib

import pytest

from touchstone import panel, service, tomledit
from touchstone.command import Result
from touchstone.config import ConfigError
from touchstone.machine import settings_directory

MACHINES = """\
# What the app may see.
# Written by hand.
code = [
    "~/code",  # mine
    "~/work",
]
sessions = true  # with my rights

[machines.studio]
name = "Studio"

# The one in the cupboard.
[machines.workshop]
name = "Workshop"
host = "workshop"

[steward]
acts = false
"""


@pytest.fixture
def machine(tmp_path, monkeypatch):
    monkeypatch.setenv("HOME", str(tmp_path))
    monkeypatch.setenv("XDG_CONFIG_HOME", str(tmp_path / "config"))
    monkeypatch.setenv("XDG_STATE_HOME", str(tmp_path / "state"))
    path = settings_directory() / "machines.toml"
    path.parent.mkdir(parents=True)
    path.write_text(MACHINES)
    path.chmod(0o600)
    return path


@pytest.mark.parametrize(
    ("at", "to"),
    [
        (("sessions",), False),
        (("sessions",), None),
        (("terminals",), True),
        (("code",), ["~/one"]),
        (("machines", "workshop", "host"), 'odd "name" \\ # no comment'),
        (("machines", "workshop", "at_once"), 7),
        (("machines", "workshop"), None),
        (("machines", "garage"), {"name": "Garage", "code": []}),
        (("steward", "budget"), 1.5),
        (("ci", "repository"), "owner/name"),
        (("production", "owner/site", "url"), "https://site.example"),
        (("dictation",), None),
    ],
)
def test_one_setting_changes_and_nothing_else(at, to):
    done = tomledit.change(MACHINES, at, to)
    wanted = tomllib.loads(MACHINES)
    inside = wanted
    for name in at[:-1]:
        inside = inside.setdefault(name, {})
    inside.pop(at[-1], None)
    if to is not None:
        inside[at[-1]] = to
    assert tomllib.loads(done) == wanted
    gone = {"sessions": "with my rights", "code": "mine", "workshop": "in the cupboard"}
    for note in gone.values():
        assert note in done or gone.get(at[-1]) == note
    assert done.startswith("# What the app may see.\n# Written by hand.\n")


def test_comments_stay_where_they_are():
    done = tomledit.change(MACHINES, ("sessions",), False)
    assert "sessions = false  # with my rights\n" in done
    gone = tomledit.change(MACHINES, ("machines", "workshop"), None)
    assert "cupboard" not in gone and '[machines.studio]\nname = "Studio"\n' in gone
    assert tomledit.change(MACHINES, ("sessions",), True) == MACHINES


def test_what_stands_in_braces_is_changed_there():
    text = 'model = { author = { name = "a" }, login = "subscription" }  # both\n'
    done = tomledit.change(text, ("model", "author", "name"), "b")
    assert done.endswith("  # both\n") and tomllib.loads(done)["model"]["author"]["name"] == "b"


def test_an_empty_file_gets_its_first_setting():
    assert tomledit.change("", ("sessions",), True) == "sessions = true\n"
    done = tomledit.change("", ("machines", "a"), {"name": "A"})
    assert done == '[machines.a]\nname = "A"\n'


def test_a_way_to_write_it_that_is_not_known_is_refused():
    with pytest.raises(ConfigError, match="in the file itself"):
        tomledit.change("[[many]]\na = 1\n", ("many",), None)


def test_all_changes_or_none(machine):
    good = panel.Change(at=("terminals",), to=True)
    with pytest.raises(ConfigError, match="at_once"):
        panel.change("machines", (good, panel.Change(at=("machines", "studio", "at_once"), to=900)))
    assert machine.read_text() == MACHINES
    kept = panel.change("machines", (good,))
    assert kept.values["terminals"] and kept.values["steward"]["budget"] == 1.0
    assert "budget" not in kept.written["steward"]
    assert machine.stat().st_mode & 0o777 == 0o600


def test_a_file_with_a_mistake_is_told_and_not_lost(machine):
    machine.write_text('sessions = "perhaps"\n')
    assert "sessions" in panel.state().machine.problem
    with pytest.raises(ConfigError, match="was not adopted"):
        panel.change("owner/other", ())


def test_a_service_begins_again_with_other_values(machine, tmp_path, monkeypatch):
    told, checked = [], []
    monkeypatch.setattr(service.sys, "platform", "darwin")

    def tell(command):
        told.append(command[1])
        # The older one has ended, and everything else works.
        return Result(1 if command[1] == "print" else 0, "", "")

    monkeypatch.setattr(service, "_tell", tell)
    given = ["serve", "--all", "--allow", "a@example.com", "--project", "x=y/z", "--port", "8642"]
    service.install("serve", given, tmp_path / "serve.log")
    place = tmp_path / "Library/LaunchAgents/touchstone.serve.plist"
    running = panel.start_with(
        "serve", {"--allow": ["a@example.com", "b@example.com"]}, checked.append
    )
    assert running.arguments["--allow"] == ("a@example.com", "b@example.com")
    command = plistlib.loads(place.read_bytes())["ProgramArguments"]
    assert "--all" in command and command[command.index("--project") + 1] == "x=y/z"
    assert checked[0][0] == "serve" and told.count("bootstrap") == 2
    # The same values again leave it running.
    panel.start_with("serve", {"--port": ["8642"]}, checked.append)
    assert told.count("bootstrap") == 2
    panel.restart("serve")
    assert told.count("bootstrap") == 3
