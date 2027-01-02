"""Who may do what: the rules, and that every way in asks them."""

import dataclasses
import sqlite3

import pytest
from conftest import GOOD, fix, git, verdict, write
from pydantic import ValidationError

from touchstone import runner
from touchstone.permissions import (
    TOOLS,
    Actor,
    FileRules,
    PermissionDenied,
    Permissions,
    RoleRules,
    matches,
)
from touchstone.toolbox import Desk, Toolbox, ToolError


def ruled(tools, channel="terminal", **rules):
    config = tools.config.model_copy(update={"permissions": Permissions(**rules)})
    return dataclasses.replace(tools, config=config, actor=Actor(channel=channel, name="somebody"))


def refusals(tools):
    return [
        (row["actor"], row["action"], row["reason"]) for row in tools.audit.entries(refused=True)
    ]


@pytest.mark.parametrize(
    ("path", "pattern", "fits"),
    [
        ("infra/a/b.tf", "infra/", True),
        ("src/infra/b.tf", "infra/", False),
        ("a/b/Secret.JSON", "*.json", True),
        ("docs/a.md", "docs/*.md", True),
        ("other/a.md", "docs/*.md", False),
        ("x/.github/workflows/ci.yml", "**/.github/", True),
        ("x/github/ci.yml", "**/.github/", False),
    ],
)
def test_patterns(path, pattern, fits):
    assert matches(path, [pattern]) is fits


@pytest.mark.parametrize(
    "path", [".env", "a/.ENV.local", "deploy/ID_RSA", "x.PEM", ".netrc", "a/.GIT/config"]
)
def test_built_in_secrets_cannot_be_opened_by_any_configuration(path):
    rules = FileRules(writable=("**", "*", path))
    assert rules.why_not_read(path)
    assert rules.why_not_change(path)


def test_an_example_of_a_secret_file_is_readable():
    assert FileRules().why_not_read(".env.example") == ""


@pytest.mark.parametrize("deny", [("nope",), ("report_fix",), ("recal",)])
def test_denying_a_tool_that_is_not_there_or_needed_is_a_mistake(deny):
    with pytest.raises(ValidationError):
        Permissions(author=RoleRules(deny=deny))


def test_a_program_can_never_be_given_a_persons_decision():
    for channel in ("unattended", "mcp"):
        with pytest.raises(ValidationError):
            Permissions(**{channel: ("approve",)})


def test_the_toolbox_follows_the_rules(tools, repository):
    write(repository, {"vault/a.txt": "private", "gen/b.py": "x = 1\n"})
    rules = Permissions(
        files=FileRules(secret=("vault/",), readonly=("gen/",)),
        author=RoleRules(deny=("write_file",)),
    )
    box = Toolbox(
        Desk(
            run="r",
            role="author",
            tree=repository,
            project=tools.config.project,
            sandbox=tools.config.sandbox,
            memory=tools.config.memory,
            permissions=rules,
            journal=tools.journal.path,
            calls=20,
        )
    )
    assert box.call("search", pattern="private") == "no match"
    assert "x = 1" in box.call("read_file", path="gen/b.py")
    for tool, more in {
        "read_file": {"path": "vault/a.txt"},
        "edit_file": {"path": "gen/b.py", "old_text": "1", "new_text": "2"},
        "write_file": {"path": "new.py", "content": ""},
    }.items():
        with pytest.raises(ToolError):
            box.call(tool, **more)
    assert set(rules.tools("author")) == set(TOOLS["author"]) - {"write_file"}


def test_a_search_that_never_ends_is_stopped(tools, repository, monkeypatch):
    monkeypatch.setattr("touchstone.toolbox._SEARCH", 0.2)
    write(repository, {"a.txt": "ab" * 2000 + "!\n"})
    desk = Desk(
        run="r",
        role="reviewer",
        tree=repository,
        project=tools.config.project,
        sandbox=tools.config.sandbox,
        memory=tools.config.memory,
        permissions=Permissions(),
        journal=tools.journal.path,
        calls=5,
    )
    with pytest.raises(ToolError, match="too long"):
        Toolbox(desk).call("search", pattern=r"(?:(?:a|b|ab)+)+(?<!b)$\b\B")


@pytest.mark.parametrize(
    ("files", "rules", "reason"),
    [
        ({"locked/a.py": "x"}, {"readonly": ("locked/",)}, "read-only"),
        ({"other/a.py": "x"}, {"writable": ("src/", "tests/", "code_under_test.py")}, "not among"),
        ({".env": "TOKEN=1"}, {}, "credential"),
    ],
)
def test_what_tests_wrote_behind_the_tools_back_is_thrown_away(tools, model, files, rules, reason):
    """The stand-in writes to the tree directly, as code run by `run_tests` can."""
    tools = ruled(tools, files=FileRules(**rules))
    model.author = [fix(GOOD | files)]
    state = runner.start(tools, "audit")
    assert state["outcome"] == "forbidden"
    assert reason in state["detail"]
    assert tools.forge.pulls == []
    assert refusals(tools)[0][:2] == ("model:author", "change")


def test_a_link_in_a_change_is_thrown_away(tools, model):
    def work(box):
        (box._root / "link").symlink_to("/etc")
        fix()(box)

    model.author = [work]
    assert "symbolic link" in runner.start(tools, "audit")["detail"]


def test_an_exported_change_is_judged_by_the_rules_where_it_is_published(tools, tmp_path):
    state = runner.start(tools, "audit", rehearsal=True)
    runner.export(state, tmp_path / "change.json")
    strict = ruled(tools, files=FileRules(readonly=("code_under_test.py",)))
    assert runner.publish_exported(strict, tmp_path / "change.json")["outcome"] == "forbidden"
    assert tools.forge.pulls == []


def test_programs_do_only_what_they_were_given(tools, model):
    careful = ruled(tools, "unattended", unattended=("rehearse",))
    with pytest.raises(PermissionDenied):
        runner.start(careful, "audit")
    assert model.tasks == []
    assert runner.start(careful, "audit", rehearsal=True)["outcome"] == "rehearsed"
    with pytest.raises(PermissionDenied):
        runner.start(ruled(tools, "mcp"), "audit", rehearsal=True)


@pytest.mark.parametrize(
    ("channel", "account", "rules", "reason"),
    [
        ("unattended", "owner", {}, "only a person"),
        ("mcp", "owner", {"mcp": ("read", "rehearse")}, "only a person"),
        ("terminal", "guest", {}, "has read permission"),
        ("terminal", "stranger", {}, "has no permission"),
        ("terminal", "owner", {"approvers": ("lead",)}, "not one of the approvers"),
    ],
)
def test_who_may_not_approve(tools, model, channel, account, rules, reason):
    model.reviewer = [verdict("reject", "Unsure.")]
    run = runner.start(tools, "audit")["run"]
    tools.forge.account = account
    with pytest.raises(PermissionDenied, match=reason):
        runner.answer(ruled(tools, channel, **rules), run, "approve")
    assert tools.forge.pulls[0]["draft"]
    assert refusals(tools)[-1][1] == "approve"

    # A refusal decides nothing: whoever may can still answer.
    tools.forge.account = "owner"
    allowed = ruled(tools, approvers=("OWNER",), approver_level="admin")
    assert runner.answer(allowed, run, "approve")["outcome"] == "proposed"
    last = tools.audit.entries()[-1]
    assert (last["actor"], last["action"], last["allowed"]) == ("owner", "approve", 1)


def test_refused_tool_calls_are_kept(tools, model):
    def work(box):
        with pytest.raises(ToolError):
            box.call("read_file", path=".env")
        fix()(box)

    model.author = [work]
    runner.start(tools, "audit")
    assert ("model:author", "read_file", ".env may hold a credential") in refusals(tools)


def test_entries_cannot_be_changed_and_tampering_shows(tools):
    runner.start(tools, "audit")
    with sqlite3.connect(tools.journal.path) as connection:
        for statement in ("DELETE FROM audit", "UPDATE audit SET allowed = 1"):
            with pytest.raises(sqlite3.IntegrityError, match="never"):
                connection.execute(statement)
        assert tools.audit.broken() is None
        connection.execute("DROP TRIGGER audit_is_fixed")
        connection.execute("UPDATE audit SET actor = 'nobody' WHERE id = 2")
    assert tools.audit.broken() == 2


def test_changed_rules_are_noted_once(tools):
    runner.start(tools, "audit", rehearsal=True)
    runner.start(tools, "audit", rehearsal=True)
    runner.start(ruled(tools, approver_level="admin"), "audit", rehearsal=True)
    assert [row["action"] for row in tools.audit.entries()].count("rules") == 2


def test_a_finished_run_leaves_no_patch_and_no_tree(tools, repository):
    left = tools.workspace.place / "tree-old"
    left.mkdir()
    state = runner.start(tools, "audit")
    assert list(tools.workspace.place.iterdir()) == []
    with sqlite3.connect(tools.journal.path.parent / "checkpoints.sqlite") as connection:
        count = connection.execute(
            "SELECT COUNT(*) FROM checkpoints WHERE thread_id = ?", (state["run"],)
        )
        assert count.fetchone() == (0,)
    assert git(repository, "status", "--porcelain") == ""
