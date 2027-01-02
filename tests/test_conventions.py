"""Where work lies and how it is called: the rules, and what is not as they say."""

import pytest
from pydantic import ValidationError

from touchstone import conventions
from touchstone.conventions import Changed, Rules, Work


def test_places_and_names_follow_from_the_rules():
    rules, work = Rules(), Work(type="fix", scope="api", topic="slow-login")
    assert rules.place("/code", "App", "app", is_alone=True) == "/code/app"
    assert rules.place("/code/", "My App", "app-ios", is_alone=False) == "/code/my-app/app-ios"
    assert rules.tree("/code/app", "/code", "App", "app", work) == "/code/.worktrees/app/slow-login"
    assert rules.name("app", work) == "fix(api)/slow-login"
    assert rules.name("app", Work(topic="x")) == "feat/x"


@pytest.mark.parametrize(
    ("title", "why"),
    [
        ("fix(api): retry the login", ""),
        ("feat: add a door", ""),
        ("feat(ui)!: take the door away", ""),
        ("Fix the login", "form"),
        ("mend(api): retry", "form"),
        ("fix(api):retry", "form"),
        ("fix: " + "a" * 68, "length"),
        ("fix: " + "a" * 67 + " (#1234)", ""),
    ],
)
def test_a_title_is_as_agreed_or_it_is_said_why(title, why):
    assert Rules().fits("commit", title) == why


def test_a_scope_can_be_required_and_a_pattern_be_another():
    assert Rules(scope="required").fits("pull", "fix: retry") == "form"
    own = Rules(pull="[{type}] {subject}", types=("bug",))
    assert own.fits("pull", "[bug] It is slow") == ""
    assert own.fits("pull", "bug: It is slow") == "form"


@pytest.mark.parametrize(
    "given",
    [
        {"worktree": "{root}/{repo}"},
        {"worktree": "trees/{repo}/{topic}"},
        {"single": "{root}/../{repo}"},
        {"branch": "{type}/{topic}/{who}"},
        {"commit": "{type}: {subject"},
        {"types": ()},
    ],
)
def test_rules_in_which_things_would_meet_are_refused(given):
    with pytest.raises(ValidationError):
        Rules(**given)


def test_a_project_may_have_rules_of_its_own():
    conventions.change(Changed(rules=Rules(longest=60)))
    conventions.change(Changed(rules=Rules(longest=100), project="App"))
    assert (conventions.of("App").longest, conventions.of("Other").longest) == (100, 60)
    conventions.change(Changed(project="App"))
    assert conventions.of("App").longest == 60


def test_what_is_elsewhere_or_named_otherwise_is_listed():
    def folder(path, is_main=True):
        return {"folder": path, "name": path.rpartition("/")[2], "is_main": is_main}

    there = {"machine": "here", "root": "/code"}
    there["folders"] = [folder("/code/app"), folder("/code/app-ios"), folder("/x/app", False)]
    along = {"open": [{"title": "A door"}], "commits": [{"title": "Merge x"}, {"title": "fix: y"}]}
    repositories = [
        {"repository": "me/app", "development": along},
        {"repository": "me/app-ios", "development": None},
    ]
    found = conventions.strays([{"name": "App", "repositories": repositories}], [there])
    assert [(each["kind"], each["what"], each["wanted"]) for each in found] == [
        ("checkout", "/code/app", "/code/app/app"),
        ("checkout", "/code/app-ios", "/code/app/app-ios"),
        ("pull", "A door", "{type}({scope}): {subject}"),
    ]


@pytest.mark.parametrize(
    ("title", "read"),
    [
        ("0903\uff5cTWEAK\uff5cbatch text rendering", ("TWEAK", "batch text rendering")),
        ("0903 | patch | login fails", ("PATCH", "login fails")),
        ("0903\uff5c优化\uff5c批次文字", ("TWEAK", "批次文字")),
        ("0903\uff5cOTHER\uff5cx", None),
        ("Fix the login", None),
    ],
)
def test_a_session_called_as_agreed_says_what_kind_it_was(title, read):
    assert Rules().read(title) == read


def test_sessions_may_be_called_otherwise():
    rules = Rules(session="[{type}] {subject}", kinds=({"name": "Bug"}, {"name": "Idea"}))
    assert rules.read("[bug] The door") == ("Bug", "The door")
    assert rules.read("0903\uff5cPATCH\uff5cThe door") is None
    with pytest.raises(ValidationError):
        Rules(session="{date} {subject}")
