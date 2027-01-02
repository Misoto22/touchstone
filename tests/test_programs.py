"""The providers' own programs on a machine: signing in from elsewhere, and the rest."""

import tomllib

import pytest
from starlette.testclient import TestClient
from test_control import settle

from touchstone import choices, serving
from touchstone.choices import Usual
from touchstone.control.jobs import Job, Jobs, to_its_end
from touchstone.control.programs import Programs, Wish
from touchstone.control.routes import Control, routes
from touchstone.control.settings import Machine, Settings
from touchstone.gate import Gate

CLAUDE = """#!/bin/sh
[ "$2" = login ] || { echo "$CLAUDE_CONFIG_DIR $*"; exit 4; }
echo "If the browser didn't open, visit:"
echo "https://claude.ai/oauth/authorize?state=secret"
printf 'Paste code here > '
read code
[ "$code" = right-code ] && echo "Login successful." || { echo "Invalid code"; exit 1; }
"""
CODEX = """#!/bin/sh
printf '1. Open\\n   \\033[94mhttps://auth.openai.com/codex/device\\033[0m\\n'
printf '   \\033[94mABCD-12345\\033[0m\\n'
sleep 60
"""
GROK = """#!/bin/sh
echo "Open this URL in a browser to sign in:"
echo "  https://cursor.com/api/auth/login?challenge=secret"
echo "Waiting for the sign-in to finish..."
echo "CODE"
sleep 60
"""


@pytest.fixture
def control(tmp_path, monkeypatch):
    bin_ = tmp_path / ".local" / "bin"
    bin_.mkdir(parents=True)
    for name, text in (("claude", CLAUDE), ("codex", CODEX), ("grok", GROK)):
        (bin_ / name).write_text(text)
        (bin_ / name).chmod(0o755)
    monkeypatch.setenv("HOME", str(tmp_path))
    monkeypatch.setenv("XDG_CONFIG_HOME", str(tmp_path / "config"))
    return Control(Settings(machines={"here": Machine(name="Here")}), tmp_path / "audit.sqlite")


@pytest.fixture
def client(control):
    gate = Gate((), local=True)
    app = serving.build(serving.Desk(()), gate, routes(control, gate))
    return TestClient(app, base_url="http://localhost", headers={"X-Touchstone": "1"})


def begin(client, provider, **wish):
    told = client.post(f"/v1/control/machines/here/programs/{provider}", json=wish)
    assert told.status_code == 202, told.text
    return told.json()["id"]


def job(client, id_):
    return next(each for each in client.get("/v1/control").json()["jobs"] if each["id"] == id_)


@pytest.mark.parametrize(("code", "ok"), [("right-code", True), ("wrong-code", False)])
def test_signing_in_hands_the_page_out_and_the_code_in(client, control, code, ok):
    changed = []
    control.programs.changed = lambda *at: changed.append(at)
    id_ = begin(client, "claude", deed="sign_in")
    settle(lambda: job(client, id_)["question"])
    asked = job(client, id_)
    assert asked["question"]["url"].endswith("state=secret") and asked["question"]["wants_answer"]
    told = client.post(f"/v1/control/jobs/{id_}/answer", json={"text": code})
    assert told.status_code == 204
    settle(lambda: job(client, id_)["ok"] is not None)
    done = job(client, id_)
    assert (done["ok"], done["question"]) == (ok, None)
    assert "secret" not in str(done["lines"]) and code not in str(done)
    assert ok or done["detail"].endswith("Invalid code")
    assert changed == [("claude", "here")]
    assert client.post(f"/v1/control/jobs/{id_}/answer", json={"text": code}).status_code == 409


def test_a_page_that_wants_a_code_is_told_with_it_and_can_be_given_up(client):
    id_ = begin(client, "codex", deed="sign_in")
    settle(lambda: job(client, id_)["question"])
    assert job(client, id_)["question"] == {
        "url": "https://auth.openai.com/codex/device",
        "code": "ABCD-12345",
        "wants_answer": False,
    }
    assert client.request("DELETE", f"/v1/control/jobs/{id_}", json={}).status_code == 204
    settle(lambda: job(client, id_)["ok"] is False)


@pytest.mark.parametrize("code", ["", "ABCD-1234"])
def test_a_page_that_may_want_no_code_is_opened_at_once(client, tmp_path, code):
    (tmp_path / ".local" / "bin" / "grok").write_text(GROK.replace("CODE", code))
    id_ = begin(client, "grok", deed="sign_in")
    settle(lambda: (job(client, id_)["question"] or {"code": None})["code"] == code)
    asked = job(client, id_)
    assert asked["question"]["url"].endswith("challenge=secret")
    assert not asked["question"]["wants_answer"] and "secret" not in str(asked["lines"])
    assert client.request("DELETE", f"/v1/control/jobs/{id_}", json={}).status_code == 204


def test_an_account_gets_a_folder_of_its_own(client):
    choices.add_account("work")
    choices.add_account("more")
    assert choices.add_account("work") == "work-2"
    path = choices.settings_directory() / choices.FILE
    assert set(tomllib.loads(path.read_text())["claude"]) == {"work", "work-2", "more"}
    id_ = begin(client, "claude", deed="sign_out", account="work")
    settle(lambda: job(client, id_)["ok"] is not None)
    # It says itself how it ended, and that counts.
    assert not job(client, id_)["ok"]
    assert job(client, id_)["lines"][0].endswith("/.claude-work auth logout")


def test_only_known_programs_and_machines(client):
    for at in ("here/programs/other", "there/programs/claude"):
        told = client.post(f"/v1/control/machines/{at}", json={"deed": "update"})
        assert told.status_code == 422


def test_what_reads_there_ends_when_the_connection_does():
    job = Job("x", "x", "x")
    argv = ["/bin/sh", "-c", to_its_end("read never; echo on")]
    begun = Jobs().begin(job, lambda each: each.run(argv, ends_itself=True))
    settle(lambda: begun._process)
    begun._process.stdin.close()
    settle(lambda: begun.ok is not None)
    assert begun.ok is False and "on" not in begun.lines


def test_an_installer_is_fetched_from_its_provider_alone():
    asked = []
    shells = {"far": lambda command: asked.append(command) or ["true"]}
    Programs(shells, frozenset(), Jobs()).do("far", "codex", Wish(deed="install"))
    assert "https://chatgpt.com/codex/install.sh" in asked[0] and "set -e" in asked[0]


def test_what_is_usual_on_a_machine_is_kept(client):
    given = {"provider": "codex", "name": "gpt-x", "effort": "high", "mode": "auto"}
    assert client.post("/v1/control/machines/here/usual", json=given).status_code == 204
    assert choices.usual("here") == Usual(**given) and choices.usual("there") == Usual()
