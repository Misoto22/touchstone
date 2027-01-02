import dataclasses

import pytest
from conftest import fix
from starlette.testclient import TestClient

from touchstone import cli, founding, runner, serving
from touchstone.actions import Activity, Kept, Workflow
from touchstone.ci_jobs import Job, Jobs
from touchstone.command import Result
from touchstone.config import ConfigError, Loop
from touchstone.development import Change, Development
from touchstone.gate import Gate
from touchstone.permissions import Permissions

ME_NAME = "Tailscale-User-Login"
ME = {ME_NAME: "Me@example.com"}


class Actions:
    """Stands in for GitHub Actions."""

    def __init__(self):
        self.busy = ()
        self.along = {"someone/app": Development(open_issues=2)}

    def read(self, names):
        flow = Workflow(
            id=1,
            name="CI",
            title="a change",
            branch="main",
            url="https://github.com/x/y/actions/runs/1",
            proposed=False,
            state="running",
            started="2027-01-01T00:00:00Z",
            finished=None,
            done=1,
            total=3,
        )
        return {name: Activity(workflows=(flow,) if name in self.busy else ()) for name in names}

    def icon(self, name):
        return {"someone/project": b"a picture", "someone/app": None}.get(name, b"")

    def jobs(self, name, run):
        return Jobs(jobs=(Job(id=run, name="test", state="running", url=f"https://x/{name}"),))

    def development(self, names):
        return {name: Kept(self.along.get(name), at="2999-01-01T00:00:00+00:00") for name in names}

    def of(self, owner):
        return (f"{owner}/app", "someone/project")


@pytest.fixture
def desk(tools, repository, monkeypatch, tmp_path):
    monkeypatch.setattr(
        runner, "assemble", lambda root, actor: dataclasses.replace(tools, actor=actor)
    )
    return serving.Desk(
        (repository,), ("someone/*",), actions=Actions(), kept=tmp_path / "shelves.json"
    )


@pytest.fixture
def client(desk):
    app = serving.build(desk, Gate(("me@example.com",), local=False))
    return TestClient(app, base_url="http://machine.tailnet.ts.net", headers=ME)


def shown(client, name="project"):
    """The one repository of a project."""
    projects = client.get("/v1/projects").json()["projects"]
    [repository] = next(each for each in projects if each["name"] == name)["repositories"]
    return repository


def test_it_shows_what_a_project_does(client, tools, model):
    seen = []

    def work(box):
        seen.append(shown(client))
        fix()(box)

    model.author = [work]
    runner.start(tools, "audit")
    [during] = seen
    assert during["watched"] and during["runs"][0]["outcome"] is None
    assert during["runs"][0]["stages"][2] | {"started": ""} == {
        "name": "repair",
        "state": "running",
        "usual": None,
        "rounds": 1,
        "started": "",
        "seconds": None,
        "result": "",
        "detail": "",
        "model": None,
        "tokens": None,
    }
    after = shown(client)
    assert after["pulls"][0]["url"] == "https://github.com/someone/project/pull/1"
    assert after["pulls"][0]["agent"] == "audit"
    [agent] = after["agents"]
    assert (agent["name"], agent["source"]) == ("audit", "code")
    assert agent["subjects"][0]["title"] == "Correctness" and agent["subjects"][0]["begun"]
    assert after["searched"] == [{"loop": "audit", "searched": 0, "total": 2}]


def test_a_project_has_its_icon(client, desk):
    found = client.get("/v1/repositories/someone/project/icon")
    assert found.content == b"a picture" and found.headers["content-type"] == "image/png"
    assert client.get("/v1/repositories/someone/app/icon").status_code == 503
    assert (
        client.get("/v1/repositories/someone/app/icon", headers={ME_NAME: "x"}).status_code == 403
    )
    # One that is not shown is not asked for.
    desk.actions.icon = lambda name: pytest.fail(name)
    assert client.get("/v1/repositories/no/such/icon").status_code == 404


def test_the_jobs_of_a_workflow_run_are_told(client, desk):
    found = client.get("/v1/repositories/someone/project/workflows/7/jobs").json()
    assert [(each["id"], each["state"]) for each in found["jobs"]] == [(7, "running")]
    desk.actions.jobs = lambda *asked: pytest.fail(str(asked))
    assert client.get("/v1/repositories/no/such/workflows/7/jobs").status_code == 404
    assert client.get("/v1/repositories/someone/project/workflows/x/jobs").status_code == 404


def test_projects_with_something_going_on_come_first(client, desk):
    desk.actions.busy = ("someone/project",)
    found = client.get("/v1/projects").json()["projects"]
    assert [each["name"] for each in found] == ["project", "app"]
    assert [each["repositories"][0]["watched"] for each in found] == [True, False]
    assert found[0]["repositories"][0]["actions"]["workflows"][0]["total"] == 3


def test_several_repositories_can_be_one_project(client, desk, tools):
    desk.groups = {"app": ("other/site", "someone/project")}
    runner.start(tools, "audit")
    found = client.get("/v1/projects").json()["projects"]
    # A repository of the same name keeps its owner, and the order is the operator's.
    assert {each["name"]: [r["repository"] for r in each["repositories"]] for each in found} == {
        "app": ["other/site", "someone/project"],
        "someone/app": ["someone/app"],
    }
    assert client.get("/v1/runs").json()["runs"][0]["project"] == "app"
    assert client.get("/v1/results").json()["results"][0]["project"] == "app"


def test_each_agent_shows_its_latest_runs(client, tools, monkeypatch):
    more = {name: Loop.model_validate({"focus": "x"}) for name in ("audit", "security")}
    config = tools.config.model_copy(update={"loop": more})
    for number in range(8):
        tools.journal.start(f"run{number}", "audit" if number else "security")
        tools.journal.finish(f"run{number}", "clean", "")
    busy = dataclasses.replace(tools, config=config)
    monkeypatch.setattr(runner, "assemble", lambda root, actor: busy)
    runs = [run["loop"] for run in shown(client)["runs"]]
    assert runs == ["audit"] * 6 + ["security"]


def test_runs_and_results_name_their_project(client, tools):
    runner.start(tools, "audit")
    assert client.get("/v1/runs").json()["runs"][0]["repository"] == "someone/project"
    measured = client.get("/v1/results?days=7").json()
    assert measured["days"] == 7 and measured["results"][0]["pulls"] == 1
    assert client.get("/v1/results?days=nonsense").json()["days"] == 30


def test_only_named_accounts_may_look(desk):
    app = serving.build(desk, Gate(("me@example.com",), local=False))
    here = TestClient(app, base_url="http://localhost")
    assert here.get("/v1/projects").status_code == 401
    other = {"Tailscale-User-Login": "other@example.com"}
    assert here.get("/v1/projects", headers=other).status_code == 403
    assert here.get("/v1/projects", headers=ME).status_code == 200
    local = TestClient(serving.build(desk, Gate((), local=True)), base_url="http://localhost")
    assert local.get("/v1/projects").status_code == 200
    assert local.get("/v1/projects", headers=other).status_code == 403


def test_a_web_page_cannot_reach_it_under_another_name(desk):
    app = serving.build(desk, Gate((), local=True))
    page = TestClient(app, base_url="http://evil.example")
    assert page.get("/v1/projects").status_code == 400


TASKS = "/v1/repositories/someone/project/tasks"


@pytest.fixture
def open_client(tools, repository, monkeypatch):
    """The project lets the app set tasks."""
    rules = Permissions(app=("read", "task"))
    config = tools.config.model_copy(update={"permissions": rules})
    monkeypatch.setattr(
        runner, "assemble", lambda _, actor: dataclasses.replace(tools, actor=actor, config=config)
    )
    desk = serving.Desk((repository,), actions=Actions())
    app = serving.build(desk, Gate(("me@example.com",), local=False))
    return TestClient(app, base_url="http://machine.tailnet.ts.net", headers=ME)


def test_it_only_reads_unless_a_project_allows_more(client, tools):
    for method in ("put", "delete", "patch"):
        assert getattr(client, method)("/v1/projects").status_code == 405
    assert client.post(TASKS, json={"text": "Add a button"}).status_code == 403
    assert tools.journal.queued() == () and not shown(client)["takes_tasks"]


def test_a_task_is_set_shown_and_taken_back(open_client, tools):
    made = open_client.post(TASKS, json={"text": " Add a button "})
    assert made.status_code == 201 and made.json()["text"] == "Add a button"
    assert made.json()["by"] == ME[ME_NAME]
    project = shown(open_client)
    assert project["takes_tasks"] and [each["text"] for each in project["tasks"]] == [
        "Add a button"
    ]
    gone = {"headers": {"content-type": "application/json"}}
    assert open_client.delete(f"{TASKS}/{made.json()['id']}", **gone).status_code == 204
    assert open_client.delete(f"{TASKS}/{made.json()['id']}", **gone).status_code == 409
    assert shown(open_client)["tasks"] == []


def test_an_agent_can_be_told_to_run_now(open_client, tools):
    assert open_client.post(TASKS, json={"agent": "audit"}).status_code == 201
    assert tools.journal.queued()[0].loop == "audit"


@pytest.mark.parametrize(
    ("sent", "status"),
    [
        ({"json": {"text": "  "}}, 422),
        ({"json": {"agent": "nobody"}}, 422),
        ({"json": {"text": "x", "more": 1}}, 422),
        ({"json": {"text": "x" * 4001}}, 422),
        ({"json": {"text": "x" * 30_000}}, 413),
        ({"data": {"text": "from a web page"}}, 415),
        ({"json": {"text": "x"}, "headers": {"Tailscale-User-Login": "you@example.com"}}, 403),
    ],
)
def test_what_is_no_task_is_refused(open_client, tools, sent, status):
    assert open_client.post(TASKS, **sent).status_code == status
    assert tools.journal.queued() == ()


def test_nobody_sets_tasks_for_a_project_that_is_not_here(open_client):
    other = "/v1/repositories/someone/else/tasks"
    assert open_client.post(other, json={"text": "x"}).status_code == 422


def test_a_project_can_stay_hidden(desk, tools, monkeypatch):
    hidden = tools.config.model_copy(update={"permissions": Permissions(app=())})
    monkeypatch.setattr(
        runner, "assemble", lambda root, actor: dataclasses.replace(tools, config=hidden)
    )
    assert desk.runs() == [] and desk.results(30) == {}
    # Nor what GitHub says of it, when `owner/*` names it too.
    assert [each.name for each in desk.projects()] == ["app"]


def test_what_goes_wrong_inside_stays_inside(desk):
    def broken(names):
        raise RuntimeError("/Users/somebody/secret")

    desk.actions.read = broken
    app = serving.build(desk, Gate((), local=True))
    client = TestClient(app, base_url="http://localhost", raise_server_exceptions=False)
    answer = client.get("/v1/projects")
    assert answer.status_code == 500 and "secret" not in answer.text


def test_serve_wants_to_know_who_may_look(repository, capsys):
    assert cli.main(["serve", str(repository)]) == 2
    assert "--allow" in capsys.readouterr().err


def test_serve_answers_on_a_port_or_behind_a_socket(repository, config, monkeypatch, capsys):
    places = []
    monkeypatch.setenv("HOME", str(repository))
    monkeypatch.setattr(cli, "configuration", lambda root: config)
    monkeypatch.setattr(
        cli.uvicorn, "run", lambda app, **how: places.append((how.get("port"), how.get("uds")))
    )
    for more in ([], ["--socket", "/there/serve.sock"]):
        assert cli.main(["serve", str(repository), "--local", "--port", "8650", *more]) == 0
    assert places == [(8650, None), (None, "/there/serve.sock")]
    assert capsys.readouterr().out.count("answering on") == 1


def test_serve_prints_a_service_for_the_same_arguments(repository, config, monkeypatch, capsys):
    monkeypatch.setattr(cli, "configuration", lambda root: config)
    monkeypatch.setattr("touchstone.service.sys.platform", "linux")
    arguments = ["--allow", "me@example.com", "--actions", "someone/*", "--service"]
    arguments += ["--project", "My app=someone/project,someone/site"]
    assert cli.main(["serve", str(repository), *arguments]) == 0
    printed = capsys.readouterr().out
    assert f"serve {repository} --port 8642 --allow me@example.com" in printed
    assert "--actions 'someone/*'" in printed and "touchstone-serve" in printed
    assert "--project 'My app=someone/project,someone/site'" in printed


@pytest.mark.parametrize(
    "projects", [["A=x/y", "B=x/y"], ["A=x/y", "A=x/z"], ["A="], ["=x/y"], ["A=x/*"]]
)
def test_a_project_is_made_of_repositories_of_its_own(repository, config, monkeypatch, projects):
    monkeypatch.setattr(cli, "configuration", lambda root: config)
    options = [part for each in projects for part in ("--project", each)]
    try:
        assert cli.main(["serve", str(repository), "--local", *options]) == 2
    except SystemExit as error:
        assert error.code == 2


def change(number, checks):
    return Change(
        number=number,
        title="a fix",
        url="https://x.y",
        author="me",
        draft=False,
        updated="2027-01-01T00:00:00Z",
        checks=checks,
    )


def test_a_pull_request_is_as_github_has_it(client, desk, tools, model):
    model.author = [fix()]
    runner.start(tools, "audit")
    desk.actions.along["someone/project"] = Development(open=(change(1, "failed"),))
    assert shown(client)["pulls"][0]["checks"] == "failed"
    desk.actions.along["someone/project"] = Development()
    assert shown(client)["pulls"] == [], "merged, and the journal has not heard of it yet"
    desk.actions.along["someone/project"] = Development(
        open=tuple(change(number, "passed") for number in range(2, 52))
    )
    assert shown(client)["pulls"], "there are more than were read"


def test_a_mistake_in_the_configuration_is_told_and_logged_once(client, monkeypatch, capsys):
    def broken(root, actor):
        raise ConfigError("unknown key: secret_name")

    monkeypatch.setattr(runner, "assemble", broken)
    monkeypatch.setattr(serving, "hosted", lambda root: "someone/project")
    found = [shown(client) for _ in range(2)][1]
    assert "has a mistake" in found["problem"] and "secret_name" not in found["problem"]
    assert found["actions"]["workflows"] is None
    assert capsys.readouterr().err.count("unknown key") == 1


def test_repositories_of_two_owners_with_one_name_stay_apart(client, desk):
    desk.others = ("someone/*", "other/app")
    names = [each["name"] for each in client.get("/v1/projects").json()["projects"]]
    assert {"someone/app", "other/app", "project"} == set(names)


def test_an_agent_says_what_it_looks_for_and_its_owner_chooses(open_client, tools):
    tools.workspace.fetch()
    as_json = {"Content-Type": "application/json"}
    at = "/v1/repositories/someone/project/agents/audit/subjects"
    made = open_client.post(at, json={"title": "Dates", "focus": "Dates in local time."})
    assert made.status_code == 201
    own = made.json()["id"]
    assert open_client.post(f"{at}/main", json={"is_on": False}).status_code == 204
    [agent] = [each for each in shown(open_client)["agents"] if each["name"] == "audit"]
    found = {each["id"]: each for each in agent["subjects"]}
    assert not found["main"]["is_on"] and found["main"]["total"] == 2
    assert found[own]["is_own"] and found[own]["focus"] == "Dates in local time."
    assert open_client.request("DELETE", f"{at}/main", headers=as_json).status_code == 409
    gone = open_client.request("DELETE", f"{at}/{own}", headers=as_json)
    assert gone.status_code == 204
    assert open_client.post(f"{at}/unknown", json={"is_on": False}).status_code == 422
    assert open_client.post(at, json={"title": " ", "focus": "x"}).status_code == 422


def test_what_agents_look_for_is_not_changed_by_who_only_reads(client):
    at = "/v1/repositories/someone/project/agents/audit/subjects/main"
    assert client.post(at, json={"is_on": False}).status_code == 403


def test_a_project_stays_where_its_owner_puts_it(client, desk):
    def shelves():
        return {
            each["name"]: each["shelf"] for each in client.get("/v1/projects").json()["projects"]
        }

    # Nothing has happened in the app lately, and agents work on the project.
    assert shelves() == {"app": "side", "project": "main"}
    assert client.post("/v1/projects/app/shelf", json={"shelf": "hidden"}).status_code == 204
    assert shelves()["app"] == "hidden"
    assert shown(client, "app")["development"] is None
    assert client.post("/v1/projects/app/shelf", json={"shelf": "attic"}).status_code == 422
    assert client.post("/v1/projects/other/shelf", json={"shelf": "main"}).status_code == 422


def test_a_new_project_is_made_at_github_and_shown_from_then_on(client, monkeypatch):
    asked = []

    def gh(*arguments):
        asked.append(arguments)
        return Result(0, "https://github.com/someone/garden\n", "")

    monkeypatch.setattr(founding, "gh", gh)
    made = client.post("/v1/projects", json={"name": "garden", "description": " Beds and seeds "})
    assert made.status_code == 201 and made.json() == {"id": "someone/garden"}
    assert asked == [
        ("repo", "create", "garden", "--private", "--add-readme", "--description", "Beds and seeds")
    ]
    assert shown(client, "garden")["repository"] == "someone/garden"

    client.post("/v1/projects", json={"name": "shed", "owner": "club", "is_private": False})
    assert asked[-1] == ("repo", "create", "club/shed", "--public", "--add-readme")
    for name in ("", "--public", "a b", "a/b"):
        assert client.post("/v1/projects", json={"name": name}).status_code == 422
    assert len(asked) == 2


def test_a_project_that_github_refuses_is_not_shown(client, monkeypatch):
    refused = Result(1, "", "Name already exists on this account")
    monkeypatch.setattr(founding, "gh", lambda *_: refused)
    answer = client.post("/v1/projects", json={"name": "garden"})
    assert answer.status_code == 422 and "already exists" in answer.json()["problem"]
    assert "garden" not in {each["name"] for each in client.get("/v1/projects").json()["projects"]}


def test_a_long_answer_is_sent_compressed(client):
    answer = client.get("/v1/projects")
    assert answer.headers["content-encoding"] == "gzip" and "projects" in answer.json()
