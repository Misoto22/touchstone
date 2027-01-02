"""Where projects run, from what GitHub and the machines say."""

import json
import socket
import ssl
import urllib.error
import urllib.request

import pytest

from touchstone import cloudflare
from touchstone.cloudflare import Worker, owned
from touchstone.command import Result
from touchstone.control.machines import Container, State, read
from touchstone.control.settings import Production
from touchstone.deployed import Answer, Answers, everywhere, visit

_WELL = Answer(health="up", milliseconds=120)


def _answers(answer=_WELL):
    return Answers(lambda *_: answer)


def _place(**deployment):
    usual = {"environment": "production", "at": "2027-01-01T10:00:00Z", "state": "live"}
    usual |= {"url": "https://shop.example", "log": "", "by": "someone", "commit": "abc"}
    return usual | {"version": ""} | deployment


def _repository(*deployments, homepage=""):
    told = {"deployments": list(deployments), "homepage": homepage}
    return {"repository": "me/shop", "development": told}


def test_what_runs_is_the_last_that_went_well():
    answers = _answers()
    places = _repository(
        _place(state="failed", commit="new", log="https://github.com/log"),
        _place(version="v1.2.0", by="vercel[bot]"),
        _place(environment="Preview - shop", commit="other"),
    )
    everywhere([places], [], answers)
    answers._pool.shutdown()
    [found] = everywhere([places], [], answers)
    assert (found.version, found.commit, found.state) == ("v1.2.0", "abc", "failed")
    assert (found.host, found.health, found.milliseconds) == ("vercel", "up", 120)
    assert found.log == "https://github.com/log"


def test_without_an_address_nothing_is_said_of_its_health():
    [found] = everywhere([_repository(_place(url=""))], [], _answers())
    assert (found.health, found.url) == ("unknown", "")


def test_containers_of_a_project():
    def container(name, **more):
        return Container(name=name, status="", **({"is_running": True, "project": "shop"} | more))

    machine = State(
        id="den",
        name="Den",
        is_here=False,
        containers=(
            container("shop-postgres-1", image="postgres:18", health="healthy"),
            container("shop-api-2", image="shop-api:9f3", health="healthy", started="2027-01-01"),
            container("shop-api-1", image="shop-api:7aa", is_running=False, health="unhealthy"),
            container("other", project="other"),
        ),
    )
    [found] = everywhere([{"repository": "me/shop"}], [machine], _answers())
    assert (found.machine, found.version, found.at) == ("den", "9f3", "2027-01-01")
    # One that was replaced is no fault.
    assert (found.state, found.health, len(found.services)) == ("live", "up", 2)


def test_a_survey_tells_more_of_a_container():
    line = "container\tshop-1\trunning\tUp 2 days\tshop:1\t\tabc\tshop\thealthy\t2027-01-01"
    [found] = read(line + "\ncontainer\told\texited\tExited")["containers"][:1]
    assert (found.image, found.revision, found.health) == ("shop:1", "abc", "healthy")


def test_the_owner_may_say_where_production_is():
    known = {"me/shop": Production(url="https://shop.example/health", host="den")}
    den = State(id="den", name="Den", is_here=False)
    [found] = everywhere([_repository(_place(url=""))], [den], _answers(), known)
    assert (found.machine, found.url) == ("den", "https://shop.example/health")


def test_what_is_seen_to_run_counts_more_than_what_was_reported():
    source = {"source": "https://github.com/me/shop", "is_running": True, "status": ""}
    den = State(
        id="den",
        name="Den",
        is_here=False,
        containers=(
            Container(name="db", image="ghcr.io/me/shop-db", revision="old", **source),
            Container(name="api", image="ghcr.io/me/shop@sha256:1", revision="abc", **source),
        ),
    )
    places = _repository(_place(url="", commit="new"), _place(commit="abc", version="v1.2.0"))
    [found] = everywhere([places], [den], _answers())
    assert (found.environment, found.machine) == ("production", "den")
    assert (found.commit, found.version, len(found.services)) == ("abc", "v1.2.0", 2)


def test_workers_at_cloudflare_are_found_in_the_repository_that_makes_them():
    """Cloudflare builds them itself, and GitHub knows nothing of it."""
    at = "2027-01-01T09:00:00Z"
    workers = (
        Worker(name="shop-web", at=at, domains=("shop.example", "www.shop.example")),
        Worker(name="shop-api", at=at, domains=("api.shop.example",)),
        Worker(name="shop-api-staging", at=at),
        Worker(name="other", at=at),
    )
    own = owned(workers, {"me/shop": ("shop-web", "shop-api"), "me/empty": ()})
    assert set(own) == {"me/shop"}
    told = _repository(_place(version="v2"), _place(environment="store-production"))
    found = everywhere([told], [], _answers(), None, own)
    assert [(each.service, each.environment, each.version) for each in found] == [
        ("shop-web", "production", "v2"),
        ("shop-api", "production", ""),
        ("shop-api-staging", "staging", ""),
    ]
    assert {each.host for each in found} == {"cloudflare"}
    assert found[1].url == "https://api.shop.example" and found[2].health == "unknown"


def test_a_worker_without_a_file_belongs_to_the_repository_it_is_called_after():
    worker = Worker(name="shop-app-rooms", at="2027-01-01T09:00:00Z")
    assert owned((worker,), {"me/shop": (), "me/shop-app": ()}) == {"me/shop-app": (worker,)}


def test_the_list_of_workers_is_read_from_every_account(monkeypatch):
    asked = []

    def run(argv, *, env, **_):
        asked.append((argv[1:3], env.get("CLOUDFLARE_ACCOUNT_ID")))
        told = {"name": "web", "deployed_on": "2027-01-01T09:00:00Z"}
        told |= {"references": {"domains": [{"hostname": "shop.example"}]}}
        never = {"name": "new", "deployed_on": None, "references": {}}
        answer = [{"id": "one"}, {"id": "two"}] if argv[1] == "accounts" else [told, never]
        return Result(0, json.dumps(answer), "")

    monkeypatch.setattr(cloudflare, "run", run)
    found = cloudflare.listed()
    assert [each.domains for each in found] == [("shop.example",)] * 2
    assert asked[1:] == [(["workers", "list"], "one"), (["workers", "list"], "two")]


def test_a_host_that_tells_github_nothing_is_known_by_the_homepage():
    place = _repository(homepage="https://shop.vercel.app")
    place["development"]["commits"] = [{"at": "2027-01-01T09:00:00Z"}]
    [found] = everywhere([place], [], _answers())
    assert (found.environment, found.host, found.at) == (
        "production",
        "vercel",
        "2027-01-01T09:00:00Z",
    )
    # Whoever says more of it says it alone.
    worker = Worker(name="shop", at="2027-01-02", domains=("shop.vercel.app",))
    [found] = everywhere([place], [], _answers(), workers={"me/shop": (worker,)})
    assert found.host == "cloudflare"
    place["development"]["homepage"] = "https://pypi.org/project/shop/"
    assert everywhere([place], [], _answers()) == []


def test_a_name_that_only_keeps_approvals_is_no_place():
    assert everywhere([_repository(_place(environment="keys", url=""))], [], _answers()) == []


def test_the_owner_may_name_the_containers():
    container = Container(
        name="a1-web-1", status="", is_running=True, project="a1", image="web:2", health="healthy"
    )
    machine = State(id="den", name="Den", is_here=False, containers=(container,))
    own = {"me/shop": Production(containers="A1")}
    [found] = everywhere([{"repository": "me/shop"}], [machine], _answers(), own)
    assert (found.machine, found.version, found.health) == ("den", "2", "up")


def test_the_owner_may_say_where_people_find_it():
    place = _repository()
    place["development"]["commits"] = [{"at": "2027-01-01T09:00:00Z"}]
    answers = _answers(Answer(health="down", fault="525"))
    own = {"me/shop": Production(url="https://shop.example")}
    everywhere([place], [], answers, own)
    answers._pool.shutdown()
    [found] = everywhere([place], [], answers, own)
    assert (found.url, found.health, found.fault) == ("https://shop.example", "down", "525")


@pytest.mark.parametrize(
    ("error", "fault"),
    [
        (urllib.error.URLError(socket.gaierror(8, "no such name")), "dns"),
        (urllib.error.URLError(ssl.SSLCertVerificationError("expired")), "tls"),
        (urllib.error.URLError(ConnectionRefusedError()), "refused"),
        (TimeoutError(), "timeout"),
        (urllib.error.HTTPError("https://shop.example", 525, "", {}, None), "525"),
        (ValueError("no address"), "other"),
    ],
)
def test_why_an_address_does_not_answer(monkeypatch, error, fault):
    def fails(*_, **__):
        raise error

    monkeypatch.setattr(urllib.request.OpenerDirector, "open", fails)
    found = visit("https://shop.example")
    assert (found.health, found.fault) == ("down", fault)


def test_what_was_heard_before_is_known_after_a_start():
    answers = _answers(Answer(health="down", fault="tls"))
    answers.of("https://shop.example")
    answers._pool.shutdown()
    again = _answers()
    again.restore(json.loads(json.dumps(answers.remember())))
    assert again._known["https://shop.example"].fault == "tls"
