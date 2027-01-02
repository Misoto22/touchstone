"""The CI of the owner: what its repository says, and a change that goes all the way."""

import json

import pytest
from conftest import git
from test_control import settle

from touchstone.config import ConfigError
from touchstone.control.ci import Change, Runners, _written
from touchstone.control.jobs import Jobs
from touchstone.control.settings import Ci

ROUTES = """# Why it is so.
monitored:
  - me/shop

routes:
  me/shop:
    CI_RUNNER_LINUX: box  # the usual one
    CI_RUNNER_MACOS: '["self-hosted","macOS"]'
  me/site:
    CI_RUNNER_LINUX: box
"""
BOX = """label: box
slots: 8
max: 6
large:
  label: box-large
  max: 2
scopes:
  # The shop comes first.
  - name: shop
    url: https://github.com/me/shop
    min: 1
    max: 4
    large: true
    enabled: true
  - name: all
    url: https://github.com/me
    enabled: true
"""
MAC = """name: a-mac
labels: [xcode]
scopes:
  - name: shop
    url: https://github.com/me/shop
    enabled: true
"""
GH = """#!/bin/sh
echo "$@" >> "$HOME/asked"
case "$1 $2" in
  "repo clone") git clone -q "$HOME/origin" "$4" ;;
  "pr create") echo https://github.com/me/fleet/pull/7 ;;
  "pr merge") [ -e "$HOME/closed" ] && { echo "checks fail"; exit 1; }
    cd "$HOME/origin" && git merge -q --ff-only "$(git branch --list 'chore/*' | tr -d ' ')" ;;
  "api repos/me/shop/actions/variables?per_page=30")
    echo '{"variables":[{"name":"CI_RUNNER_LINUX","value":"other"},{"name":"X","value":"y"}]}' ;;
  "api repos/me/shop/actions/runners?per_page=100") cat "$HOME/runners" ;;
  *) exit 1 ;;
esac
"""


@pytest.fixture
def place(tmp_path, monkeypatch):
    origin = tmp_path / "origin"
    for path, text in (
        ("ci/routes.yaml", ROUTES),
        ("hosts/box/runner.yaml", BOX),
        ("hosts/mac/runner.yaml", MAC),
    ):
        (origin / path).parent.mkdir(parents=True, exist_ok=True)
        (origin / path).write_text(text)
    git(origin, "init", "-q", "-b", "main")
    git(origin, "add", ".")
    git(origin, "commit", "-q", "-m", "chore: begin")
    runners = [
        {"name": "box-runner-ab1", "busy": True, "status": "online", "labels": []},
        {"name": "box-large-runner-ab2", "busy": False, "status": "online", "labels": []},
        {"name": "box-runner-old", "busy": False, "status": "offline", "labels": []},
        {"name": "a-mac", "busy": False, "status": "online", "labels": [{"name": "xcode"}]},
    ]
    (tmp_path / "runners").write_text(json.dumps({"runners": runners}))
    (tmp_path / ".gitconfig").write_text("[user]\nname = T\nemail = t@example.com\n")
    bin_ = tmp_path / "bin"
    bin_.mkdir()
    (bin_ / "gh").write_text(GH)
    (bin_ / "gh").chmod(0o755)
    monkeypatch.setenv("HOME", str(tmp_path))
    monkeypatch.setenv("XDG_STATE_HOME", str(tmp_path / "state"))
    monkeypatch.setenv("PATH", f"{bin_}:/opt/homebrew/bin:/usr/bin:/bin")
    return tmp_path


def made(**more):
    given = {
        "apply_routes": ("sh", "-c", "echo route {repository} >> $HOME/applied"),
        "apply_pools": ("sh", "-c", "echo pool {host} {scope} >> $HOME/applied"),
        "hosts": ("box",),
    }
    return Runners(Ci(repository="me/fleet", **given | more), Jobs())


def test_it_says_where_everything_runs_and_what_is_at_work(place):
    runners = made()
    runners.read()
    runners.look()
    told = runners.told()
    shop, site = told["repositories"]
    assert shop["is_monitored"] and not site["is_monitored"]
    assert shop["routes"][0] == {
        "name": "CI_RUNNER_LINUX",
        "value": "box",
        "live": "other",
        "is_known": True,
    }
    # A variable that is not about runners stays out, and an answer that failed is not "missing".
    assert len(shop["routes"]) == 2 and not site["routes"][0]["is_known"]
    assert [each["value"] for each in shop["options"]] == [
        "box",
        "box-large",
        '["self-hosted","macOS"]',
        '["self-hosted","macOS","xcode"]',
    ]
    assert [each["value"] for each in site["options"]] == ["box"]
    box, mac = told["hosts"]
    usual, large, everyone = box["pools"]
    assert (usual["max"], usual["online"], usual["busy"], usual["can_change"]) == (4, 1, 1, True)
    assert (large["label"], large["max"], large["online"]) == ("box-large", 2, 1)
    assert (everyone["max"], everyone["online"]) == (6, None)
    assert mac["pools"][0]["online"] == 1 and not mac["pools"][0]["can_change"]


def change(runners, **wish):
    job = runners.change(Change.model_validate(wish))
    settle(lambda: job.ok is not None, 30)
    return job


def test_a_change_is_merged_and_then_applied(place):
    job = change(
        made(check=(("grep", "-q", "box-large", "ci/routes.yaml"),)),
        routes=[
            {"repository": "me/shop", "name": "CI_RUNNER_LINUX", "value": "box-large"},
            {"repository": "me/new", "name": "CI_RUNNER_LINUX", "value": "box"},
        ],
        pools=[
            {"host": "box", "scope": "shop", "field": "max", "value": 2},
            {"host": "box", "scope": "all", "field": "min", "value": 1},
        ],
    )
    assert job.ok, job.detail
    git(place / "origin", "reset", "-q", "--hard")
    routes = (place / "origin" / "ci" / "routes.yaml").read_text()
    assert "# Why it is so." in routes and "me/new:\n    CI_RUNNER_LINUX: box\n" in routes
    pools = (place / "origin" / "hosts" / "box" / "runner.yaml").read_text()
    assert pools == BOX.replace("max: 4", "max: 2").replace(
        "- name: all\n", "- name: all\n    min: 1\n"
    )
    assert (place / "applied").read_text().splitlines() == [
        "route me/shop",
        "route me/new",
        "pool box shop",
        "pool box all",
    ]


def test_what_is_not_merged_or_fails_its_check_is_applied_nowhere(place):
    wish = {"routes": [{"repository": "me/shop", "name": "CI_RUNNER_MACOS", "value": None}]}
    assert not change(made(check=(("false",),)), **wish).ok
    assert "pr create" not in (place / "asked").read_text()
    (place / "closed").write_text("")
    job = change(made(), **wish)
    assert not job.ok and job.detail.startswith("#7 is open and was not merged")
    assert not (place / "applied").exists()


def test_what_may_not_be_changed_is_refused(place):
    wish = {"pools": [{"host": "mac", "scope": "shop", "field": "max", "value": 3}]}
    assert "not changed from here" in change(made(), **wish).detail
    with pytest.raises(ConfigError, match="names no command"):
        made(apply_pools=()).change(Change.model_validate(wish))


def test_a_line_is_changed_only_where_it_was_meant():
    assert _written(ROUTES, "routes", "me/site", "CI_RUNNER_LINUX", "x") == ROUTES.replace(
        "me/site:\n    CI_RUNNER_LINUX: box", "me/site:\n    CI_RUNNER_LINUX: x"
    )
    with pytest.raises(ConfigError):
        _written(BOX, "scopes", "other", "max", "1")
