"""Models over HTTP: what is told, and what the owner chooses."""

import datetime as dt

import pytest
from starlette.testclient import TestClient
from test_serving import ME, desk, open_client, shown  # noqa: F401

from touchstone import choices, choosing, providers, serving
from touchstone.gate import Gate
from touchstone.prices import Tokens
from touchstone.providers import Standing, Window
from touchstone.usage import Usage


class Providers:
    """Stands in for the programs of the makers."""

    forgotten = ()

    def told(self):
        return (Standing(id="codex", name="ChatGPT", windows=(Window(name="Week", used=0.4),)),)

    def turn_to(self, account):
        self.forgotten += (account,)


@pytest.fixture
def asked():
    return Providers()


@pytest.fixture
def quiet(monkeypatch):
    """The real one, which asks no program."""
    monkeypatch.setattr(providers.Providers, "_is_due", lambda *_: False)
    return providers.Providers()


@pytest.fixture
def client(desk, tools, tmp_path, open_client, request):  # noqa: F811
    asked = request.getfixturevalue("quiet" if "quiet" in request.fixturenames else "asked")
    usage = Usage(tmp_path / "usage.sqlite", (tmp_path / "claude",), tmp_path / "codex")
    now = dt.datetime.now(dt.UTC)
    usage.add("gemini", "gemini-4-neon", "project", Tokens(fresh=3, out=4), now, "1")
    gate = Gate(("me@example.com",), local=False)
    app = serving.build(desk, gate, choosing.routes(desk, asked, usage, gate))
    return TestClient(app, base_url="http://machine.tailnet.ts.net", headers=ME)


def test_it_tells_what_is_left_and_what_was_used(client):
    [codex] = client.get("/v1/models").json()["providers"]
    assert (codex["name"], codex["windows"][0]["used"]) == ("ChatGPT", 0.4)
    [row] = client.get("/v1/usage?days=7").json()["rows"]
    assert (row["provider"], row["out"], row["cost"]) == ("gemini", 4, None)


def test_a_model_is_chosen_for_one_role_and_taken_back(client, tools):
    path = "/v1/repositories/someone/project/models/reviewer"
    assert shown(client)["models"]["chosen"] == []
    wish = {"provider": "codex", "name": "gpt-6-sol", "effort": "high"}
    assert client.post(path, json=wish).status_code == 204
    models = shown(client)["models"]
    assert (models["reviewer"], models["chosen"]) == (wish, ["reviewer"])
    assert models["author"]["provider"] == "claude"
    gone = client.request("DELETE", path, headers={"Content-Type": "application/json"})
    assert gone.status_code == 204
    assert shown(client)["models"]["reviewer"]["provider"] == "claude"


@pytest.mark.parametrize(
    ("role", "wish"),
    [
        ("author", {"provider": "somebody"}),
        ("author", {"provider": "codex", "name": "--config x"}),
        ("author", {"provider": "codex", "effort": "endless"}),
        ("owner", {"provider": "codex"}),
    ],
)
def test_what_is_no_model_is_refused(client, role, wish):
    path = f"/v1/repositories/someone/project/models/{role}"
    assert client.post(path, json=wish).status_code == 422


def test_only_a_known_account_can_be_switched_to(client):
    path = "/v1/models/claude/account"
    assert client.post(path, json={"account": "nobody"}).status_code == 422
    assert client.post(path, json={"account": choices.USUAL}).status_code == 204
    assert client.post("/v1/models/codex/account", json={"account": "x"}).status_code == 422


def test_every_login_can_be_given_a_name(quiet, client):
    def told(provider):
        return next(p for p in client.get("/v1/models").json()["providers"] if p["id"] == provider)

    def call(provider, **wish):
        return client.post(f"/v1/models/{provider}/name", json=wish).status_code

    here = told("codex")["environments"][0]["machine"]
    assert call("codex", machine=here, name=" Work ") == 204
    assert told("codex")["environments"][0]["account_name"] == "Work"
    assert call("codex", machine=here, name="") == 204
    assert told("codex")["environments"][0]["account_name"] == ""
    assert call("codex", machine="nowhere", name="x") == 422
    assert call("codex", machine=here, account="second", name="x") == 422
    assert call("codex", machine=here, name="x" * 31) == 422


def test_another_account_is_called_as_its_owner_wrote_it(quiet, client):
    wanted = {"Side Work": "side-work", "\u5de5\u4f5c": "account", "side work": "side-work-2"}
    for title, id_ in wanted.items():
        added = client.post("/v1/models/claude/accounts", json={"name": title})
        assert added.json() == {"account": id_}
    claude = client.get("/v1/models").json()["providers"][0]
    names = [each["name"] for each in claude["accounts"]]
    assert names[0] == "default" and set(names[1:]) == set(wanted)
