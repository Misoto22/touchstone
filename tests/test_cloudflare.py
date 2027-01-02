"""Cloudflare as the app shows it, and what may be done there, with a `cf` that is made up."""

import datetime as dt
import json
import time
from types import SimpleNamespace

import pytest
from starlette.applications import Starlette
from starlette.testclient import TestClient

from touchstone import cloudflare, cloudflare_sites, cloudflare_view
from touchstone.cloudflare import stage
from touchstone.cloudflare_view import Cloudflare, Owners
from touchstone.command import Result
from touchstone.gate import Gate

_NOW = dt.datetime.now(dt.UTC).replace(minute=0, second=0, microsecond=0)
_DATABASE = "9d54bc55-f15b-4314-9e36-109a4aaa5956"


def _hour(back, **told):
    at = (_NOW - dt.timedelta(hours=back)).strftime("%Y-%m-%d %H:%M:%S")
    return {"at": at} | told


def _version(id_, number, env):
    return {"id": id_, "number": number, "env": env}


def _deploy(version, **told):
    split = [{"version_id": version, "percentage": 100}]
    return {
        "versions": split,
        "created_on": "2027-01-01T09:00:00Z",
        "author_email": "sam@example.com",
    } | told


class Cf:
    """Answers questions, and writes down what it was told to change."""

    def __init__(self):
        self.asked, self.changed, self.refuses = [], [], ()
        self.deploys = [_deploy("v2", source="wrangler"), _deploy("v1")]
        env = {
            "DB": {"type": "d1", "database_id": _DATABASE},
            "TOKEN": {"type": "secret_text"},
            "MODE": {"type": "plain_text", "text": "do not tell"},
        }
        self.versions = [_version("v3", 3, {}), _version("v2", 2, env), _version("v1", 1, {})]
        self.tables = {
            "AS at, scriptName": [
                _hour(1, part="lantern-web", requests=90, errors=9, middle=800, high=4000),
                _hour(30, part="lantern-web", requests=50, errors=0, middle=700, high=3000),
            ],
            "SELECT scriptName AS part, count() AS requests": [
                {"part": "lantern-web", "requests": 90, "errors": 9, "middle": 810, "high": 4100}
            ],
            "AS at, zoneTag": [
                _hour(2, part="z1", requests=40, errors=1, edge=30, bytes=5000, stopped=2)
            ],
            "logs.issues": [
                {"id": "f1", "title": "no cart", "amount": 3, "last": "2027-01-01 10:00:00"}
            ],
        }

    def __call__(self, argv, *, env, **_):
        words = " ".join(argv[1:-1])
        account, zone = (env.get(f"CLOUDFLARE_{each}_ID") for each in ("ACCOUNT", "ZONE"))
        if any(each in words for each in self.refuses):
            return Result(1, "", '│ Status code: 403\n│ Body: "Authentication error"\n└')
        if "create" in argv or "purge" in argv:
            self.changed.append((argv[1:], account, zone))
            return Result(0, "", "")
        self.asked.append(words)
        if argv[1] == "sql":
            found = next((rows for part, rows in self.tables.items() if part in argv[3]), [])
            return Result(0, json.dumps({"data": found}), "")
        worker = {
            "id": "w1",
            "name": "lantern-web",
            "deployed_on": "2027-01-01T09:00:00Z",
            "references": {"domains": [{"hostname": "www.lantern.example"}]},
        }
        found = {
            "accounts list": [{"id": "a1", "name": "Harbour"}],
            "accounts subscriptions": [],
            "workers list": [worker, worker | {"id": "w2", "name": "lantern-web-staging"}],
            "workers deployments": {"deployments": self.deploys},
            "workers versions list": self.versions,
            "workers versions get": self.versions[1],
            "zones list": [{"id": "z1", "name": "lantern.example", "status": "active"}],
            "r2 buckets list": {"buckets": []},
            "d1 list": [{"uuid": _DATABASE, "name": "orders"}],
            "dns records": [
                {"name": "lantern.example", "type": "A", "content": "192.0.2.1", "proxied": True},
                {"name": "old.lantern.example", "type": "CNAME", "content": "gone.example"},
                {"name": "den.lantern.example", "type": "CNAME", "content": "1.cfargotunnel.com"},
                {"name": "_k.lantern.example", "type": "CNAME", "content": "gone.example"},
            ],
        }
        return Result(
            0, json.dumps(next((v for k, v in found.items() if words.startswith(k)), [])), ""
        )


@pytest.fixture
def cf(monkeypatch):
    made = Cf()
    monkeypatch.setattr(cloudflare, "run", made)
    monkeypatch.setattr(cloudflare_sites, "_exists", lambda name: name != "gone.example")
    monkeypatch.setattr(
        cloudflare_sites, "_certificate", lambda host: (f"{host} until 2027-02-01", "")
    )
    return made


@pytest.fixture
def notes():
    return []


@pytest.fixture
def client(cf, notes):
    control = SimpleNamespace(
        settings=SimpleNamespace(cloudflare=True),
        note=lambda *words: notes.append(words),
        lately=SimpleNamespace(add=lambda *_: None),
    )
    owners = Owners({"lantern-web": "lantern"}, {"www.lantern.example": "lantern"})
    gate = Gate((), local=True)
    made = cloudflare_view.routes(control, Cloudflare(control), lambda: owners, gate)
    return TestClient(Starlette(routes=made), base_url="http://localhost")


def _until(client, path, is_there):
    end = time.monotonic() + 5
    while not is_there(told := client.get(path).json()):
        assert time.monotonic() < end, told
        time.sleep(0.02)
    return told


def _all(client):
    return _until(
        client,
        "/v1/cloudflare",
        lambda told: (
            told["workers"]
            and told["workers"][0]["now"]
            and told["sites"]
            and told["sites"][0]["look"]
            and told["stores"]
            and told["stores"][0]["users"]
        ),
    )


def test_everything_is_put_together(client, cf):
    first = client.get("/v1/cloudflare").json()
    assert first["is_on"] and first["workers"] is None, "nothing is waited for"
    told = _all(client)
    web, staging = told["workers"]
    assert (web["project"], web["environment"], web["now"]) == (
        *("lantern", "production"),
        {"requests": 90, "errors": 9},
    )
    assert web["before"] == {"requests": 50, "errors": 0}
    assert (len(web["line"]), sum(web["line"]), web["middle"], web["high"]) == (24, 90, 810, 4100)
    assert (staging["environment"], staging["project"]) == ("staging", "")
    [site] = told["sites"]
    assert (site["project"], site["now"]["edge"], site["now"]["stopped"]) == ("lantern", 30, 2)
    assert site["look"]["certificate_ends"] == "lantern.example until 2027-02-01"
    assert site["look"]["dangling"] == ["old.lantern.example"]
    [store] = told["stores"]
    assert (store["name"], store["users"]) == ("orders", ["lantern-web", "lantern-web-staging"])
    assert told["withheld"] == [] and told["problem"] == ""
    assert not cf.changed
    month = client.get("/v1/cloudflare/sites/z1").json()
    assert (len(month["hours"]), len(month["days"])) == (24, 31)


def test_one_worker_tells_its_versions_and_keeps_what_is_secret(client):
    _all(client)
    told = _until(client, "/v1/cloudflare/workers/w1", lambda told: told["is_known"])
    assert [(each["number"], each["by"], each["source"]) for each in told["deploys"]] == [
        (2, "sam", "wrangler"),
        (1, "sam", ""),
    ]
    assert told["bindings"] == [
        {"name": "DB", "kind": "d1", "to": _DATABASE, "leads_to": "orders"},
        {"name": "TOKEN", "kind": "variable", "to": "", "leads_to": ""},
        {"name": "MODE", "kind": "variable", "to": "", "leads_to": ""},
    ]
    assert "do not tell" not in json.dumps(told)
    assert told["issues"] == [
        {"id": "f1", "title": "no cart", "count": 3, "last": "2027-01-01T10:00:00Z"}
    ]
    assert client.get("/v1/cloudflare/workers/nobody").status_code == 422


def test_what_the_login_may_not_read_is_left_out(client, cf):
    cf.refuses = ("events.httpRequests", "logs.issues", "events.kvRequests")
    told = _until(
        client, "/v1/cloudflare", lambda told: len(told["withheld"]) == 2 and told["sites"]
    )
    assert told["withheld"] == ["sites", "costs"] and told["problem"] == ""
    assert told["sites"][0]["now"] is None and told["workers"][0]["now"]["requests"] == 90
    told = _until(client, "/v1/cloudflare/workers/w1", lambda told: told["is_known"])
    assert told["issues"] is None and told["problem"] == ""


def _put_back(client, version="v1", instead_of="v2"):
    wish = {"version": version, "instead_of": instead_of}
    return client.post("/v1/cloudflare/workers/w1/version", json=wish)


def test_a_version_is_put_back_only_where_nothing_changed_since(client, cf, notes):
    _all(client)
    assert _put_back(client).status_code == 204
    [(words, account, _)] = cf.changed
    assert words[:5] == ["workers", "deployments", "create", "--worker", "lantern-web"]
    assert json.loads(words[words.index("--versions") + 1]) == [
        {"version_id": "v1", "percentage": 100}
    ]
    assert account == "a1" and "--bypass-deployment-checks" not in words
    assert notes == [("this computer", "cloudflare version", "lantern-web v1")]
    # Somebody else was faster, it never ran, or it runs already.
    for wish in ({"instead_of": "v1"}, {"version": "v9"}, {"version": "v2"}):
        assert _put_back(client, **wish).status_code == 422
    assert len(cf.changed) == 1


def test_everything_kept_of_a_site_is_thrown_away(client, cf, notes):
    _all(client)
    assert client.post("/v1/cloudflare/sites/z1/purge", json={}).status_code == 204
    [(words, _, zone)] = cf.changed
    assert words[:2] == ["cache", "purge"] and zone == "z1"
    assert json.loads(words[words.index("--body") + 1]) == {"purge_everything": True}
    assert notes == [("this computer", "cloudflare purge", "lantern.example")]
    assert client.post("/v1/cloudflare/sites/z2/purge", json={}).status_code == 422
    assert len(cf.changed) == 1


def test_a_login_that_may_not_is_told_how_it_may(client, cf):
    _all(client)
    cf.refuses = ("cache purge", "deployments create")
    for answer in (client.post("/v1/cloudflare/sites/z1/purge", json={}), _put_back(client)):
        assert answer.status_code == 422 and "cf auth login" in answer.json()["problem"]
    assert not cf.changed


def test_the_environment_is_what_the_name_ends_with():
    names = ("lantern-web", "lantern-web-staging", "lantern-preview", "test-lantern")
    assert [stage(each) for each in names] == ["production", "staging", "preview", "production"]
