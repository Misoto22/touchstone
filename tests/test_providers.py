"""Models of several makers: real processes, stand-ins for the programs."""

import datetime as dt
import json
import sys
import time
from pathlib import Path

import pytest
from conftest import FINDING

from touchstone import choices, providers
from touchstone.choices import Choice
from touchstone.config import ConfigError, Model, Models
from touchstone.control.settings import Machine
from touchstone.engines.choice import Engines
from touchstone.prices import Tokens, cost
from touchstone.toolbox import Desk

SUSPECTS = [["read_file", {"path": "code_under_test.py"}], ["report_fix", {"finding": FINDING}]]
LIMITS = {"rateLimits": {"planType": "pro", "primary": {"usedPercent": 40}}}
LIMITS["rateLimits"]["primary"] |= {"windowDurationMins": 10080, "resetsAt": 1799416342}
ROOM = {
    "groups": [
        {"name": "Gemini Models", "buckets": [{"window": "5h", "remaining_fraction": 0.75}]},
        {"name": "Claude and GPT models", "buckets": [{"window": "5h", "remaining_fraction": 0}]},
    ]
}
TAKEN_FROM_A_FILE = {"tool_name": "touchstone__read_file", "tool_input_file": "/a.json"}
LEFT = {"status": "ok", "plan": "Pro", "period": "weekly", "usedPercent": 42.5}
LEFT["resetsAt"] = "2027-01-08T00:00:00Z"


@pytest.fixture
def bin_(tmp_path, monkeypatch):
    place = tmp_path / "bin"
    place.mkdir()
    for name in ("claude", "codex", "agy", "grok"):
        source = Path(__file__).with_name(f"fake_{name}.py").read_text().split("\n", 1)[1]
        (place / name).write_text(f"#!{sys.executable}\n{source}")
        (place / name).chmod(0o755)
    monkeypatch.setenv("PATH", f"{place}:/usr/bin:/bin")

    def plan(**given):
        usual = {"seen": str(tmp_path / "seen.json"), "usage": ROOM}
        usual["answers"] = {"account/rateLimits/read": LIMITS}
        usual["grok"] = LEFT
        (place / "plan.json").write_text(json.dumps(usual | given))

    plan.seen = lambda: json.loads((tmp_path / "seen.json").read_text())
    return plan


@pytest.fixture
def work(tmp_path, repository, config):
    def run(models, role="author"):
        mine = config.model_copy(update={"model": models})
        desk = Desk(
            run="r",
            role=role,
            tree=repository,
            project=config.project,
            sandbox=config.sandbox,
            memory=config.memory,
            permissions=config.permissions,
            journal=tmp_path / "journal.sqlite",
            calls=50,
        )
        return Engines(mine).session("Be careful.", "Look around.", desk)

    return run


CODEX = Models(author=Model(provider="codex", name="gpt-6-luna", effort="low"))
GEMINI = Models(author=Model(provider="gemini", name="gemini-4-neon", effort="high"))
GROK = Models(author=Model(provider="grok", name="grok-4.7", effort="high"))


@pytest.mark.parametrize("models", [CODEX, GEMINI, GROK], ids=["codex", "gemini", "grok"])
def test_another_maker_works_through_our_tools(bin_, work, monkeypatch, models):
    monkeypatch.setenv("GH_TOKEN", "x")
    monkeypatch.setenv("OPENAI_API_KEY", "x")
    monkeypatch.setenv("GEMINI_API_KEY", "x")
    monkeypatch.setenv("XAI_API_KEY", "x")
    bin_(calls=SUSPECTS[:1])
    done = work(models)
    assert (done.failure, done.tokens_in, done.tokens_out) == ("", 100, 5)
    assert [(call.tool, call.ok) for call in done.calls] == [("read_file", True)]
    given = bin_.seen()["env"]
    assert not {"GH_TOKEN", "OPENAI_API_KEY", "GEMINI_API_KEY", "XAI_API_KEY"} & set(given)


def test_codex_is_told_everything_in_its_settings(bin_, work):
    bin_()
    done = work(CODEX)
    seen = bin_.seen()
    assert seen["settings"]["developer_instructions"] == "Be careful."
    assert seen["settings"]["model_reasoning_effort"] == "low"
    assert seen["stdin"] == "Look around."
    assert done.cost == pytest.approx(cost("gpt-6-luna", Tokens(fresh=40, cached=60, out=5)))


def test_gemini_may_read_nothing_by_itself_and_learns_our_tools_from_the_task(bin_, work):
    bin_()
    assert work(GEMINI).model == "gemini-4-neon-high"
    option = bin_.seen()["option"]
    denied = json.loads(option["--settings"])["permissions"]["deny"]
    assert {"read_file(*)", "command(*)", "write_file(*)"} <= set(denied)
    assert "### read_file" in option["--print"] and "Look around." in option["--print"]


def test_grok_finds_its_login_but_nothing_else_of_the_account(bin_, work, tmp_path, monkeypatch):
    (tmp_path / "somebody").mkdir()
    monkeypatch.setenv("HOME", str(tmp_path / "somebody"))
    bin_()
    done = work(GROK)
    assert (done.failure, done.model) == ("", "grok-4.7")
    assert done.cost == pytest.approx(cost("grok-4.7", Tokens(fresh=40, cached=60, out=5)))
    seen = bin_.seen()
    env, argv, settings = seen["env"], seen["argv"], seen["settings"]
    assert env["GROK_HOME"] == str(tmp_path / "somebody" / ".grok")
    assert env["HOME"] != str(tmp_path / "somebody")
    [(name, server)] = settings["mcp_servers"].items()
    assert (name, server["env"]["HOME"]) == ("touchstone", str(tmp_path / "somebody"))
    given = {(argv[at], argv[at + 1]) for at in range(len(argv) - 1)}
    assert {("--deny", "Read"), ("--deny", "Bash"), ("--permission-mode", "dontAsk")} <= given
    assert {("--system-prompt-override", "Be careful."), ("--effort", "high")} <= given
    assert seen["stdin"] == "Look around."
    gone = (tmp_path / "seen.deleted").read_text()
    assert ("--session-id", gone) in given, "what it kept of the session is deleted"


@pytest.mark.parametrize(
    ("plan", "why"),
    [
        ({"source": "user"}, "would not use the subscription"),
        ({"tools": ["search_tool", "use_tool", "read_file"]}, "offers other tools"),
        ({"result": {"subtype": "error_max_turns", "is_error": True}}, "ran out of turns"),
        ({"result": {"stop_reason": "max_tokens"}}, "the grok session failed"),
    ],
)
def test_a_grok_session_that_is_not_as_agreed_fails(bin_, work, plan, why):
    bin_(**plan)
    assert why in work(GROK).failure


def test_grok_says_when_it_is_signed_out(bin_, work, tmp_path, monkeypatch):
    bin_(signed_out=True)
    with pytest.raises(providers.NotSignedIn):
        providers.standing("grok")
    monkeypatch.setattr(providers, "most_used", lambda provider: providers.Window(name="", used=0))
    assert work(GROK).failure == "the grok CLI is not signed in"
    assert not (tmp_path / "seen.deleted").exists()


@pytest.mark.parametrize("told", [{"status": "noBillingData"}, LEFT | {"usedPercent": None}])
def test_grok_gets_no_work_while_it_does_not_say_what_is_used(bin_, work, told):
    bin_(grok=told)
    with pytest.raises(providers.Unread, match="does not say"):
        providers.standing("grok")
    done = work(GROK)
    assert done.exhausted and "does not say" in done.failure


@pytest.mark.parametrize(
    ("models", "plan"),
    [
        (CODEX, {"items": [{"type": "command_execution", "command": "ls"}]}),
        (CODEX, {"items": [{"type": "mcp_tool_call", "server": "another"}]}),
        (GEMINI, {"others": [["search_web", "ACTIVE"]]}),
        (GEMINI, {"others": [["read_file", "DONE"]]}),
        (GROK, {"others": [["read_file", {"target_file": "/etc/hosts"}]]}),
        (GROK, {"others": [["use_tool", {"tool_name": "another__read_file"}]]}),
        (GROK, {"others": [["use_tool", TAKEN_FROM_A_FILE]]}),
    ],
)
def test_a_session_that_goes_its_own_way_is_ended(bin_, work, models, plan):
    bin_(**plan)
    assert "a tool it was not given" in work(models).failure


def test_gemini_may_try_in_vain_what_is_denied(bin_, work):
    bin_(others=[["read_file", "ACTIVE"], ["read_file", "ERROR"]])
    assert work(GEMINI).failure == ""


def test_a_used_up_maker_waits_or_hands_over(bin_, work):
    bin_()
    low = {"max_usage": 0.3}
    alone = work(CODEX.model_copy(update=low))
    assert alone.exhausted and alone.failure.startswith("40% of the codex subscription")
    both = CODEX.model_copy(update=low | {"spare": GEMINI.author})
    done = work(both)
    assert (done.failure, done.model) == ("", "gemini-4-neon-high")


def test_a_maker_nobody_is_signed_in_to_gets_no_work(bin_, work):
    bin_(answers={})
    assert "does not say" in work(CODEX).failure


def test_each_maker_says_how_much_is_used(bin_):
    listed = "gemini-4-neon-high\tGemini Neon (High)\ngemini-4-neon-low\tGemini Neon (Low)"
    bin_(models=listed, efforts=[{"value": "high"}, {"value": "low"}, {"value": "minimal"}])
    codex = providers.standing("codex")
    assert (codex.plan, codex.windows[0].name, codex.windows[0].used) == ("pro", "Week", 0.4)
    gemini = providers.standing("gemini")
    assert [(each.name, each.used) for each in gemini.windows] == [("5 hours", 0.25)]
    [neon] = providers._gemini_models()
    assert (neon.name, neon.title, neon.efforts) == (
        "gemini-4-neon",
        "Gemini Neon",
        ("low", "high"),
    )
    grok = providers.standing("grok")
    assert (grok.plan, grok.windows[0].name, grok.windows[0].used) == ("Pro", "Week", 0.425)
    assert grok.windows[0].resets == "2027-01-08T00:00:00Z"
    assert [(each.name, each.title, each.efforts) for each in providers._grok_models()] == [
        ("grok-4.7", "Grok 4.7", ("low", "high")),
        ("grok-4.5", "Grok 4.5", ()),
    ]


def test_what_claude_prints_about_its_use_is_read():
    text = (
        "You are using your subscription\n\n"
        "Current session: 12% used · resets 3:30pm (Australia/Sydney)\n"
        "Current week (all models): 31% used · day 7 of 7 · "
        "resets Jan 2 at 9pm (Australia/Sydney)\n"
        "Current week (Fable): 0% used\n"
    )
    now = dt.datetime(2026, 12, 31, 5, tzinfo=dt.UTC)
    found = providers._claude_windows(text, now)
    assert [(each.name, each.used, each.resets) for each in found] == [
        ("5 hours", 0.12, "2027-01-01T04:30:00+00:00"),
        ("Week", 0.31, "2027-01-02T10:00:00+00:00"),
        ("Week, Fable", 0.0, None),
    ]


def test_a_choice_stands_above_the_project_until_it_is_taken_back(config):
    name = config.project.repository
    choices.choose(name, "author", Choice(provider="codex", name="gpt-6-sol", effort="high"))
    found = choices.applied(config).model
    assert (found.author.provider, found.author.name) == ("codex", "gpt-6-sol")
    assert found.author.calls == config.model.author.calls, "its limits are the project's"
    assert found.reviewer == config.model.reviewer
    choices.choose(name, "author", None)
    assert choices.applied(config) == config


def test_another_account_works_from_the_next_session_on(tmp_path, bin_, work, monkeypatch):
    monkeypatch.setenv("CLAUDE_CODE_OAUTH_TOKEN", "x")
    settings = tmp_path / "settings" / "touchstone"
    settings.mkdir(parents=True)
    (settings / "accounts.toml").write_text('[claude]\nwork = "/somewhere/claude-work"\n')
    with pytest.raises(ConfigError):
        choices.use_account("nobody")
    choices.use_account("work")
    bin_()
    work(Models())
    given = bin_.seen()["env"]
    assert given["CLAUDE_CONFIG_DIR"] == "/somewhere/claude-work"
    assert "CLAUDE_CODE_OAUTH_TOKEN" not in given
    choices.use_account(choices.USUAL)
    work(Models())
    assert "CLAUDE_CONFIG_DIR" not in bin_.seen()["env"]


def test_an_unknown_price_is_not_called_free():
    assert cost("gemini-4-neon-high", Tokens(out=5)) is None
    assert cost("claude-opus-5-6", Tokens(out=1_000_000)) == 20
    assert cost("claude-haiku-4-5-20251001", Tokens(fresh=1_000_000)) == 1


USE = "Current week (all models): 31% used · resets Jan 2 at 9pm (Australia/Sydney)"
SIGNED_IN = {"loggedIn": True, "planTier": "max_20x", "email": "somebody@example.com"}


@pytest.fixture
def machine(tmp_path):
    """A machine with these programs, reached through a shell of its own."""

    def made(**programs):
        place = tmp_path / f"machine-{len(list(tmp_path.glob('machine-*')))}"
        place.mkdir()
        for name, text in programs.items():
            (place / name).write_text(f"#!/bin/sh\n{text}\n")
            (place / name).chmod(0o755)

        def shell(command):
            # It has nothing where the programs of this machine are.
            inside = command.replace(providers._PATH, f"PATH={place}:/usr/bin:/bin; ")
            # Nor does it hand on how a command ended.
            return ["/bin/sh", "-c", f"({inside}); exit 0"]

        return providers.Place("box", "Box", shell)

    return made


def claude_(use, status):
    use, status = json.dumps({"result": use}), json.dumps(status, indent=2)
    return f"""if [ "$1" = auth ]; then echo '{status}'; else echo '{use}'; fi"""


def asked(found, until):
    """What is told once the programs have answered."""
    end = time.monotonic() + 20
    while time.monotonic() < end:
        told = {each.id: each for each in found.told()}
        if all(until(each) for each in told.values()):
            return told
        time.sleep(0.05)
    raise AssertionError(f"nobody answered: {told}")


def test_each_machine_says_what_its_own_logins_have_used(bin_, machine):
    bin_()
    box = machine(
        claude=claude_(USE, SIGNED_IN),
        agy='[ "$1" = models ] && echo "Error: Please sign in to view available models." >&2',
    )
    here = providers.Place("mac", "Mac", machine().shell)
    found = providers.Providers((here, box))
    told = asked(
        found, lambda each: each.problem and all(one.problem or one.at for one in each.environments)
    )
    mac, there = told["claude"].environments
    assert (mac.machine, mac.is_installed) == ("mac", False)
    assert mac.problem == "the claude CLI is not installed"
    assert told["claude"].problem == mac.problem, "the plain fields are about this machine"
    assert (there.machine, there.name, there.plan) == ("box", "Box", "max 20x")
    assert (there.is_installed, there.is_signed_in, there.windows[0].used) == (True, True, 0.31)
    assert "somebody" not in told["claude"].model_dump_json()
    agy = told["gemini"].environments[1]
    assert (agy.is_installed, agy.is_signed_in) == (True, False)
    assert agy.problem == "the agy CLI is not signed in"
    codex = told["codex"].environments[1]
    assert (codex.is_installed, codex.problem) == (False, "the codex CLI is not installed")


def test_every_account_says_what_it_has_used_and_not_only_the_one_that_works(
    bin_, tmp_path, monkeypatch
):
    settings = tmp_path / "config" / "touchstone"
    settings.mkdir(parents=True)
    (settings / "accounts.toml").write_text('[claude]\nwork = "/somewhere/claude-work"\n')
    monkeypatch.setenv("XDG_CONFIG_HOME", str(tmp_path / "config"))
    signed_out = json.dumps({"loggedIn": False})
    usual = claude_(USE, SIGNED_IN)
    bin_()
    program = tmp_path / "bin" / "claude"
    first = f"""if [ -n "$CLAUDE_CONFIG_DIR" ]; then echo '{signed_out}'; exit; fi"""
    program.write_text(f"#!/bin/sh\n{first}\n{usual}\n")
    found = providers.Providers()
    told = asked(found, lambda each: all(one.at for one in each.accounts))["claude"]
    first, second = told.accounts
    assert (first.is_on, first.plan, first.windows) == (True, "max 20x", told.windows)
    assert (second.id, second.is_on, second.is_signed_in, second.windows) == (
        ("work", False, False, ())
    )
    choices.use_account("work")
    found.turn_to("work")
    assert found.told()[0].windows == (), "what the other one had used is not said of this one"


def test_a_signed_out_login_is_told_from_one_that_says_nothing(machine):
    with pytest.raises(providers.NotSignedIn):
        providers.standing("claude", machine(claude=claude_("Usage: 0", {"loggedIn": False})))
    with pytest.raises(providers.Unread, match="does not say"):
        providers.standing("claude", machine(claude=claude_("Usage: 0", SIGNED_IN)))


def test_a_machine_that_is_away_keeps_what_was_known():
    gone = providers.Place("box", "Box", lambda command: ["/bin/sh", "-c", "exit 255"])
    for provider in ("claude", "codex", "gemini", "grok"):
        with pytest.raises(providers.Away):
            providers.standing(provider, gone)
    window = providers.Window(name="Week", used=0.3)
    known = providers.There(
        machine="box", name="Box", is_installed=True, is_signed_in=True, windows=(window,)
    )
    after = providers._renewed(known, providers.Away(), "now")
    assert (after.windows, after.is_signed_in, after.at) == ((window,), True, None)
    assert after.problem
    out = providers._renewed(known, providers.NotSignedIn("claude"), "now")
    assert (out.windows, out.is_installed, out.is_signed_in) == ((), True, False)


def test_the_machines_of_the_owner_are_places_and_this_one_is_always_there():
    shells = {"mac": list, "box": list}
    machines = {"box": Machine(name="Box", host="box"), "mac": Machine(name="Mac")}
    found = providers.environments(machines, shells)
    assert [(each.machine, each.shell is None) for each in found] == [("mac", True), ("box", False)]
    assert [each.machine for each in providers.environments({}, {})] == ["here"]
