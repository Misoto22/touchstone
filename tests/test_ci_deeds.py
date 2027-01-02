"""What the owner does with the CI. GitHub and docker are made up: nothing is ever deployed here."""

import json
import os
import stat
import time
from types import SimpleNamespace

import pytest
from starlette.testclient import TestClient

from touchstone import ci_deeds, ci_pages, serving
from touchstone.actions import Actions, Answer
from touchstone.control import compose
from touchstone.control.jobs import Jobs
from touchstone.control.routes import Control
from touchstone.control.settings import Deploy, Machine, Settings
from touchstone.forge import ForgeError
from touchstone.gate import Gate

AT = "/v1/repositories/a/b"
SHIP = """
name: Ship
on:
  push: {tags: ["v*"]}
  workflow_dispatch:
    inputs:
      environment: {type: choice, options: [staging, production], required: true}
      dry: {type: boolean, default: false}
jobs:
  ship:
    environment: production
    runs-on: ubuntu-latest
    steps: [{run: "npx wrangler deploy"}]
"""
CHECKS = "name: CI\non: push\njobs: {a: {runs-on: x, steps: [{run: pytest}]}}"
WHEN = "2026-01-01T00:00:00Z"


def commit(letter, title):
    return {"oid": letter * 40, "messageHeadline": title, "committedDate": WHEN}


TOLD = {
    "defaultBranchRef": {"name": "main", "target": {"history": {"nodes": [commit("c", "newest")]}}},
    "environments": {
        "nodes": [
            {
                "name": "production",
                "protectionRules": {"nodes": [{"type": "REQUIRED_REVIEWERS"}]},
            },
            {"name": "staging", "protectionRules": {"nodes": []}},
        ]
    },
    "tags": {
        "nodes": [{"name": "v2.0.0", "target": {"oid": "f" * 40, "target": commit("b", "two")}}]
    },
    "branches": {
        "nodes": [
            {"name": "topic", "target": commit("d", "x")},
            {"name": "main", "target": commit("c", "newest")},
        ]
    },
}


def asked(path, _):
    if path.endswith("pending_deployments"):
        return Answer(
            200,
            "",
            4000,
            '[{"environment": {"id": 7, "name": "production"}, "current_user_can_approve": true},'
            '{"environment": {"id": 8, "name": "vault"}, "current_user_can_approve": false}]',
        )
    if "/compare/v1.0.0...v2.0.0" in path:
        message = {"message": "fix: one\n\nmore", "committer": {"date": "2026"}}
        found = {"ahead_by": 1, "behind_by": 0, "commits": [{"sha": "e" * 40, "commit": message}]}
        return Answer(200, "", 4000, json.dumps(found))
    return Answer(404, "", 4000, "{}")


def query(text, _):
    if "environments(" in text:
        return {"repository": TOLD}
    entries = [
        {"name": name, "object": {"text": body}}
        for name, body in (("ship.yml", SHIP), ("ci.yml", CHECKS))
    ]
    return {"repository": {"object": {"entries": entries}}}


@pytest.fixture
def made(tmp_path):
    sent, problem = [], []

    def send(path, body):
        sent.append((path, body))
        if problem:
            raise ForgeError(problem[0])

    deploy = Deploy(repository="a/b", machine="here", folder="/srv/b", tag="TAG")
    settings = Settings(machines={"here": Machine(name="Here")}, deploy={"b": deploy})
    control = Control(settings, tmp_path / "control.sqlite")
    notes = []
    control.note = lambda *given: notes.append(given)
    desk = serving.Desk((), ("a/b",), actions=Actions(asked, query=query))
    gate = Gate((), local=True)
    more = [*ci_pages.routes(desk, gate), *ci_deeds.routes(desk, control, gate, send)]
    client = TestClient(serving.build(desk, gate, more), base_url="http://localhost")
    return SimpleNamespace(client=client, sent=sent, notes=notes, problem=problem)


def deploy(made, **more):
    wish = {"way": ".github/workflows/ship.yml", "ref": "v2.0.0", "environment": "production"}
    return made.client.post(f"{AT}/deploys", json=wish | more)


def test_it_is_offered_what_files_github_and_the_owner_name(made):
    told = made.client.get(f"{AT}/deploys").json()
    flow, by_hand = told["ways"]
    assert (flow["id"], flow["environments"]) == (
        ".github/workflows/ship.yml",
        ["staging", "production"],
    )
    assert (by_hand["kind"], by_hand["machine"], by_hand["takes"]) == ("compose", "here", ["tag"])
    assert {each["name"]: each["asks"] for each in told["environments"]} == {
        "production": True,
        "staging": False,
    }
    assert [(each["kind"], each["ref"][:6], each["commit"][0]) for each in told["versions"]] == [
        ("tag", "v2.0.0", "b"),
        ("branch", "main", "c"),
        ("branch", "topic", "d"),
        ("commit", "cccccc", "c"),
    ]
    # Where things are on that machine is nobody's business.
    assert "/srv" not in str(told)


def test_a_workflow_is_started_once_with_the_environment_where_it_asks_for_it(made):
    assert deploy(made).status_code == 202
    assert made.sent == [
        (
            "repos/a/b/actions/workflows/ship.yml/dispatches",
            {"ref": "v2.0.0", "inputs": {"environment": "production"}},
        )
    ]
    assert made.notes == [("this computer", "deploy", "a/b v2.0.0 to production")]


def test_what_github_refuses_is_told_and_not_tried_again(made):
    made.problem.append("GitHub refused: no")
    answer = deploy(made)
    assert (answer.status_code, answer.json()["problem"]) == (422, "GitHub refused: no")
    assert len(made.sent) == 1


@pytest.mark.parametrize(
    "more",
    [
        {"way": ".github/workflows/ci.yml"},
        {"way": "elsewhere"},
        {"ref": "c" * 40},
        {"ref": ""},
        {"ref": "a..b"},
        {"ref": "--help"},
        {"ref": "x;reboot"},
        {"environment": "moon"},
        {"inputs": {"command": "x"}},
        {"inputs": {"dry": "perhaps"}},
        {"command": "x"},
    ],
)
def test_nothing_else_can_be_asked_for(made, more):
    assert deploy(made, **more).status_code == 422
    assert made.sent == []


def test_a_run_is_begun_again_or_stopped(made):
    for deed, path in (("failed", "rerun-failed-jobs"), ("all", "rerun"), ("cancel", "cancel")):
        assert made.client.post(f"{AT}/workflows/4/{deed}", json={}).status_code == 202
        assert made.sent.pop()[0] == f"repos/a/b/actions/runs/4/{path}"
    assert made.client.post(f"{AT}/workflows/4/delete", json={}).status_code == 422
    assert made.client.post("/v1/repositories/a/other/workflows/4/all", json={}).status_code == 422
    assert made.sent == [] and len(made.notes) == 3


def test_only_what_waits_for_the_owner_gets_an_answer(made):
    at = f"{AT}/workflows/4/approval"
    told = made.client.get(at).json()["environments"]
    assert told == [{"name": "production", "may": True}, {"name": "vault", "may": False}]
    no = made.client.post(at, json={"environments": ["production", "vault"], "is_yes": True})
    assert no.status_code == 422 and made.sent == []
    assert made.client.post(at, json={"environments": ["production"], "is_yes": False}).is_success
    assert made.sent[0][1] == {"environment_ids": [7], "state": "rejected", "comment": ""}


def test_what_lies_between_two_versions(made):
    told = made.client.get(f"{AT}/between?base=v1.0.0&head=v2.0.0").json()
    assert (told["ahead"], told["behind"], told["commits"][0]["title"]) == (1, 0, "fix: one")
    assert made.client.get(f"{AT}/between?base=v1.0.0").status_code == 422


DOCKER = """#!/bin/sh
echo "$TAG $*" >> "$LOG"
case "$*" in
  *"ps -q"*) echo one; echo two;;
  "inspect"*one) echo "sha256:aaa postgres:16";;
  "inspect"*two) echo "sha256:bbb ghcr.io/a/b:1.0.0";;
  *"config --images"*) echo postgres:16; echo "ghcr.io/a/b:$TAG";;
  *pull*never*) ;;
  *" pull"*) [ -z "$NOPULL" ];;
  *" up "*) [ "$TAG" != "$BAD" ];;
esac
"""


@pytest.fixture
def docker(tmp_path, monkeypatch):
    """A `docker` that only writes down what it was asked."""
    log, program = tmp_path / "log", tmp_path / "bin" / "docker"
    program.parent.mkdir()
    program.write_text(DOCKER)
    program.chmod(program.stat().st_mode | stat.S_IEXEC)
    given = {"PATH": f"{program.parent}:/usr/bin:/bin", "LOG": str(log)}

    def go(ref="v2.0.0", folder=str(tmp_path), **env):
        plan = Deploy(repository="a/b", machine="here", folder=folder, tag="TAG", drops_v=True)
        named = [f"{name}={value}" for name, value in (given | env).items()]
        shells = {"here": lambda command: ["/usr/bin/env", *named, "/bin/sh", "-c", command]}
        job = compose.begin("b", plan, ref, shells, Jobs())
        until = time.monotonic() + 10
        while job.ok is None and time.monotonic() < until:
            time.sleep(0.01)
        return job, log.read_text().splitlines() if log.exists() else []

    assert os.access(program, os.X_OK)
    return go


def test_an_image_is_pulled_and_then_started(docker):
    job, asked = docker()
    assert (job.ok, job.detail, job.title) == (True, "", "Deploy v2.0.0 to production")
    assert [each.split()[4:] for each in asked if " pull" in each or " up " in each] == [
        ["pull"],
        ["up", "-d", "--no-build", "--wait", "--wait-timeout", "180"],
    ]
    assert all(each.startswith("2.0.0 ") for each in asked)


def test_what_does_not_run_goes_back_to_what_ran(docker):
    job, asked = docker(BAD="2.0.0")
    assert job.ok is False and "the earlier one runs again" in job.detail
    assert "2.0.0 tag sha256:bbb ghcr.io/a/b:1.0.0" in asked
    assert asked[-1].startswith("1.0.0 compose") and "--pull never" in asked[-1]


def test_where_there_is_no_image_nothing_is_touched(docker):
    job, asked = docker(NOPULL="1")
    assert job.ok is False and "could not be pulled" in job.detail
    assert not any(" up " in each for each in asked)
    job, _ = docker(folder="/nowhere")
    assert job.ok is False and "folder" in job.detail


def test_only_what_is_a_tag_gets_to_the_machine(docker):
    with pytest.raises(Exception, match="no image can have this tag"):
        docker(ref="topic/one")


def test_it_goes_only_to_a_machine_of_the_owner():
    with pytest.raises(ValueError, match="no machine called moon"):
        Settings(deploy={"b": Deploy(repository="a/b", machine="moon", folder="/srv")})
    for folder in ("relative", "/srv; reboot", "/srv/$(id)"):
        with pytest.raises(ValueError, match="folder"):
            Deploy(repository="a/b", machine="here", folder=folder)
