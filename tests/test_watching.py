"""Several projects on one machine, and settings that the project does not carry."""

import dataclasses
from types import SimpleNamespace

import pytest
from conftest import git, write

from touchstone import adopting, cli, machine, runner, watching
from touchstone.config import ConfigError, Model, Models
from touchstone.permissions import Actor

FAR = "https://github.com/someone/project.git"


@pytest.fixture
def home(tmp_path, monkeypatch):
    monkeypatch.delenv("TOUCHSTONE_STATE", raising=False)
    monkeypatch.setenv("XDG_STATE_HOME", str(tmp_path / "states"))
    monkeypatch.setenv("XDG_CONFIG_HOME", str(tmp_path / "settings"))
    return tmp_path


def test_an_adopted_project_needs_no_file_of_its_own(home, remote):
    root = machine.checkout_for("someone/project")
    root.parent.mkdir(parents=True)
    git(home, "clone", "--quiet", str(remote), str(root))
    git(root, "remote", "set-url", "origin", FAR)
    settings = adopting.adopt("someone/project", merges=True)
    assert settings == str(home / "settings/touchstone/someone--project.toml")
    config = machine.configuration(root)
    assert sorted(config.loop) == ["audit", "devops", "docs", "security"]
    assert config.permissions.unattended == ("rehearse", "publish", "merge")
    assert config.permissions.app == ("read", "task")
    assert machine.adopted() == (root,)
    tools = runner.assemble(root, Actor(channel="unattended", name="machine"))
    assert tools.journal.path.parent == root.parent


def test_the_file_of_the_project_goes_first(home, repository):
    git(repository, "remote", "set-url", "origin", FAR)
    kept = machine.settings_for("someone/project")
    kept.parent.mkdir(parents=True)
    kept.write_text("version = 99")
    with pytest.raises(ConfigError, match="someone--project"):
        machine.configuration(repository)
    write(repository, {"touchstone.toml": "nonsense = true"})
    with pytest.raises(ConfigError, match=r"repository/touchstone\.toml"):
        machine.configuration(repository)


def test_settings_of_another_project_are_refused(home, repository):
    git(repository, "remote", "set-url", "origin", FAR)
    kept = machine.settings_for("someone/project")
    kept.parent.mkdir(parents=True)
    text = 'version = 3\n[project]\nrepository = "someone/other"\ntest = ["true"]\n'
    kept.write_text(text + '[sandbox]\nkind = "host"\n[loop.audit]\n')
    with pytest.raises(ConfigError, match="someone/other"):
        machine.configuration(repository)


def test_the_trial_says_whether_the_tests_pass(tools, repository):
    assert adopting.trial(tools) == ""
    write(repository, {"tests/test_bad.py": "raise SystemExit(1)\n"})
    git(repository, "add", "--all")
    git(repository, "commit", "--quiet", "--message=bad")
    git(repository, "push", "--quiet", "origin", "main")
    assert "exited with 1" in adopting.trial(tools)


def test_projects_take_turns_and_one_that_fails_is_left_alone(tools, monkeypatch, capsys):
    clock, begun = [0.0], []
    monkeypatch.setattr(watching.time, "monotonic", lambda: clock[0])
    monkeypatch.setattr(
        watching.time, "sleep", lambda seconds: clock.__setitem__(0, clock[0] + seconds)
    )
    for name in ("recover", "take", "merge", "follow_up"):
        monkeypatch.setattr(runner, name, lambda tools: None)

    def start(tools, loop):
        begun.append((tools.config.project.repository, loop, clock[0]))
        return {"repository": tools.config.project.repository}

    def report(state):
        if len(begun) == 9:
            raise KeyboardInterrupt
        return state["repository"] != "a/bad"

    monkeypatch.setattr(runner, "start", start)
    projects = []
    for name in ("a/bad", "b/good"):
        project = tools.config.project.model_copy(update={"repository": name})
        config = tools.config.model_copy(update={"project": project})
        projects.append(dataclasses.replace(tools, config=config))
    with pytest.raises(KeyboardInterrupt):
        watching.watch(projects, 600, report)
    assert [name for name, _, _ in begun] == ["a/bad", "b/good"] * 3 + ["b/good"] * 3
    assert [at for _, _, at in begun] == [600.0 * each for each in range(9)]
    assert "in a/bad; leaving it alone" in capsys.readouterr().err


def test_nothing_begins_before_the_sandbox_is_up(tools, monkeypatch):
    clock, begun = [0.0], []
    monkeypatch.setattr(watching.time, "monotonic", lambda: clock[0])
    monkeypatch.setattr(
        watching.time, "sleep", lambda seconds: clock.__setitem__(0, clock[0] + seconds)
    )
    sandbox = SimpleNamespace(check=lambda: "docker is not running" if clock[0] < 40 else "")
    for name in ("recover", "take", "merge", "follow_up"):
        monkeypatch.setattr(runner, name, lambda tools: None)

    def start(tools, loop):
        begun.append(clock[0])
        raise KeyboardInterrupt

    monkeypatch.setattr(runner, "start", start)
    with pytest.raises(KeyboardInterrupt):
        watching.watch([dataclasses.replace(tools, sandbox=sandbox)], 600, lambda state: True)
    assert begun == [40.0]


def test_watching_all_needs_a_project(home, capsys):
    assert cli.main(["watch", "--all"]) == 2
    assert "touchstone adopt" in capsys.readouterr().err


def test_a_used_up_provider_stops_only_those_who_use_it(tools, monkeypatch):
    clock, begun = [0.0], []
    monkeypatch.setattr(watching.time, "monotonic", lambda: clock[0])
    monkeypatch.setattr(
        watching.time, "sleep", lambda seconds: clock.__setitem__(0, clock[0] + seconds)
    )
    for name in ("recover", "take", "merge", "follow_up"):
        monkeypatch.setattr(runner, name, lambda tools: None)
    monkeypatch.setattr(runner, "resume", lambda tools, run: begun.append("resumed") or {})

    def start(tools, loop):
        begun.append(tools.config.project.repository)
        if begun.count("b/other") == 2:
            raise KeyboardInterrupt
        return {}

    monkeypatch.setattr(runner, "start", start)
    projects = []
    for name, provider, paused in (("a/one", "claude", "run"), ("b/other", "codex", None)):
        project = tools.config.project.model_copy(update={"repository": name})
        models = Models(author=Model(provider=provider))
        config = tools.config.model_copy(update={"project": project, "model": models})
        journal = SimpleNamespace(paused=lambda paused=paused: paused, queued=tuple)
        projects.append(dataclasses.replace(tools, config=config, journal=journal))
    with pytest.raises(KeyboardInterrupt):
        watching.watch(projects, 600, lambda state: True)
    assert begun == ["resumed", "b/other"] * 2
