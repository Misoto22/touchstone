"""What Tailscale says of this machine and of the way to others."""

import json

import pytest

from touchstone import tailnet
from touchstone.config import ConfigError


@pytest.fixture
def says(tmp_path, monkeypatch):
    """A `tailscale` that answers by its words, and what it was asked."""
    answers = tmp_path / "answers"
    answers.mkdir()
    program = tmp_path / "tailscale"
    program.write_text(
        "#!/bin/sh\n"
        f'echo "$TAILSCALE_BE_CLI $*" >> {tmp_path}/asked\n'
        f'cat "{answers}/$1" 2>/dev/null || {{ echo "stopped" >&2; exit 1; }}\n'
    )
    program.chmod(0o755)
    monkeypatch.setattr(tailnet, "program", lambda: str(program))

    def say(word: str, text: str) -> None:
        (answers / word).write_text(text)

    say.asked = lambda: (tmp_path / "asked").read_text().splitlines()
    return say


def test_its_own_words_are_passed_on_when_it_refuses(says):
    with pytest.raises(ConfigError, match="stopped"):
        tailnet.read()


def test_the_app_is_told_not_to_open_its_window(says):
    says("status", json.dumps({"BackendState": "Running"}))
    assert tailnet.read().is_running
    assert says.asked() == ["1 status --json"]


@pytest.mark.parametrize(
    ("pong", "route"),
    [
        ("pong from barn (100.0.0.9) via 10.0.0.9:41641 in 6ms\n", (6, "")),
        ("pong from barn (100.0.0.9) via DERP(syd) in 31ms\n", (31, "syd")),
        (
            "pong from barn (100.0.0.9) via DERP(syd) in 90ms\n"
            "pong from barn (100.0.0.9) via 10.0.0.9:41641 in 7ms\n",
            (7, ""),
        ),
    ],
)
def test_the_last_answer_tells_the_way(says, pong, route):
    says("ping", pong)
    found = tailnet.route("100.0.0.9")
    assert (found.milliseconds, found.relay) == route


def test_no_answer_is_no_way(says):
    assert tailnet.route("100.0.0.9") is None


def test_the_places_of_the_relays_go_by_their_code(says):
    syd = {"RegionCode": "syd", "RegionName": "Sydney", "Latitude": -33.9, "Longitude": 151.2}
    says("debug", json.dumps({"Regions": {"5": syd}}))
    assert tailnet.regions()["syd"].name == "Sydney"
