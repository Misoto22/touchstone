import dataclasses
import json
import plistlib

import anyio
import pytest
from conftest import fix, git, verdict
from mcp import Client

from touchstone import cli, console, runner, watching
from touchstone.conversation import Comment
from touchstone.engines import Session
from touchstone.permissions import Permissions


class Clock:
    """Time that passes only while somebody sleeps."""

    def __init__(self):
        self.now = 0

    def monotonic(self):
        return self.now

    def sleep(self, seconds):
        self.now += seconds


@pytest.fixture
def command(tools, monkeypatch, repository):
    monkeypatch.setattr(
        runner, "assemble", lambda root, actor: dataclasses.replace(tools, actor=actor)
    )
    return lambda *arguments: cli.main(["--repository", str(repository), *arguments])


def test_init_writes_a_configuration_that_loads(repository, capsys):
    git(repository, "remote", "set-url", "origin", "git@github.com:someone/project.git")
    assert cli.main(["--repository", str(repository), "init"]) == 0
    from touchstone.config import load

    config = load(repository / "touchstone.toml")
    assert config.project.repository == "someone/project"
    assert config.model.login == "subscription"
    assert cli.main(["--repository", str(repository), "init"]) == 2
    assert "exists already" in capsys.readouterr().err


def test_a_run_can_be_shown_afterwards(command, model, capsys):
    model.reviewer = [verdict("reject", "Unsure.")]
    assert command("run", "audit") == 0
    run = capsys.readouterr().out.split()[0]
    assert command("show", run) == 0
    shown = capsys.readouterr().out
    assert "report_verdict" in shown and "stand-in, brief" in shown
    assert command("show", "nope") == 2


def test_watch_resumes_a_paused_run_and_gives_up_when_runs_keep_failing(
    command, model, monkeypatch, capsys
):
    clock = Clock()
    monkeypatch.setattr(watching, "time", clock)
    model.failures = [
        Session(failure="the window is used", exhausted=True),
        *[Session(failure="the claude session failed")] * 3,
    ]
    assert command("watch", "--every", "30m") == 0
    lines = [line for line in capsys.readouterr().out.splitlines() if ": " in line]
    runs = [line.split()[0] for line in lines if line[0] != "C"]
    assert runs[0] == runs[1], "the paused run is continued first"
    assert len(set(runs)) == 3
    assert clock.now == 3 * 1800


def test_watch_takes_up_a_pull_request_between_two_runs(command, tools, model, monkeypatch, capsys):
    class Until(Clock):
        def sleep(self, seconds):
            super().sleep(seconds)
            if self.now == 600:
                say = Comment("c", "owner", "Why?", person=True, own=True)
                tools.forge.pulls[0]["comments"] = [say]
            if self.now > 1800:
                raise KeyboardInterrupt

    model.author = [fix(), lambda box: box.call("report_nothing", summary="Because.")]
    monkeypatch.setattr(watching, "time", Until())
    assert command("watch", "--every", "1h") == 130
    lines = [line for line in capsys.readouterr().out.splitlines() if ": " in line]
    assert [line.split()[1] for line in lines] == ["proposed:", "kept:"]


def test_another_assistant_can_ask_but_not_decide(tools):
    state = runner.start(tools, "audit")

    rules = Permissions(mcp=("read", "rehearse"))
    config = tools.config.model_copy(update={"permissions": rules})
    open_tools = dataclasses.replace(tools, config=config)

    async def ask():
        async with Client(console.build(open_tools)) as client:
            names = {tool.name for tool in (await client.list_tools()).tools}
            shown = await client.call_tool("show_run", {"run": state["run"]})
            found = await client.call_tool("list_findings", {})
            refused = await client.call_tool("rehearse", {"loop": "nope"})
            return names, shown.content[0].text, found.content[0].text, refused

    names, shown, found, refused = anyio.run(ask)
    assert names == {
        "list_runs",
        "show_run",
        "list_findings",
        "search_history",
        "show_results",
        "rehearse",
    }
    assert "publish" in shown and "last() reads past the end" in found
    assert refused.is_error and "no loop" in refused.content[0].text


def test_an_assistant_is_shown_only_the_tools_it_may_use(tools):
    async def ask():
        async with Client(console.build(tools)) as client:
            return {tool.name for tool in (await client.list_tools()).tools}

    assert "rehearse" not in anyio.run(ask)


def test_an_approval_has_to_be_typed_at_a_terminal(command, tools, model, monkeypatch, capsys):
    model.reviewer = [verdict("reject", "Unsure.")]
    command("run", "audit")
    run = capsys.readouterr().out.split()[0]
    assert command("answer", run, "approve") == 2
    assert "only a person" in capsys.readouterr().err

    monkeypatch.delenv("CI", raising=False)
    monkeypatch.setattr(cli.sys.stdin, "isatty", lambda: True, raising=False)
    monkeypatch.setattr("builtins.input", lambda prompt: "y")
    assert command("answer", run, "approve") == 1
    assert tools.forge.pulls[0]["draft"]
    monkeypatch.setattr("builtins.input", lambda prompt: "1")
    assert command("answer", run, "approve") == 0
    assert not tools.forge.pulls[0]["draft"]

    assert command("audit", "--refused") == 0
    assert "only a person" in capsys.readouterr().out
    assert command("audit", "--verify") == 0


def test_permissions_are_explained(command, capsys):
    assert command("permissions") == 0
    shown = capsys.readouterr().out
    assert "reviewer    list_files, search, read_file, report_verdict" in shown
    assert command("permissions", ".env", ".github/workflows/ci.yml", "src/a.py") == 0
    shown = capsys.readouterr().out
    assert "may hold a credential" in shown
    assert "yes, a person looks" in shown and "yes, no person needed" in shown


@pytest.mark.parametrize("platform", ["darwin", "linux"])
def test_a_service_runs_watch(command, monkeypatch, capsys, platform):
    monkeypatch.setattr("touchstone.service.sys.platform", platform)
    assert command("service", "--every", "6h") == 0
    shown = capsys.readouterr().out
    assert "watch" in shown and "6h" in shown
    if platform == "darwin":
        agent = plistlib.loads(shown.encode())
        assert agent["ProgramArguments"][:2] == ["/usr/bin/caffeinate", "-s"]
        assert agent["ProgramArguments"][-1] == "6h"
        assert agent["KeepAlive"] == {"SuccessfulExit": False}, "one that failed comes back"
    else:
        assert "Restart=on-failure" in shown


def test_coverage_and_results_are_shown(command, capsys):
    assert command("run", "audit") == 0
    capsys.readouterr()
    assert command("coverage") == 0
    assert "0 of 2 files searched (0%)" in capsys.readouterr().out
    assert command("results") == 0
    assert "1: 0 merged, 0 declined, 1 open" in capsys.readouterr().out
    assert command("results", "--json") == 0
    assert json.loads(capsys.readouterr().out)[0]["pulls"] == 1


def test_a_follow_up_with_nothing_to_do_says_so(command, capsys):
    assert command("follow-up") == 0
    assert "no open pull request" in capsys.readouterr().out
