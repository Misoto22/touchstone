"""What agents look for, one subject after another."""

import pytest

from touchstone import runner, subjects
from touchstone.config import LOOPS, ConfigError, Loop

WEB = {"web/page.tsx": "1", "api.py": "2", ".github/workflows/ci.yml": "3"}


@pytest.fixture
def usual(tools):
    """A project that kept the usual audit."""
    loop = Loop.model_validate(LOOPS["audit"])
    return tools.config.model_copy(update={"loop": {"audit": loop}})


def names(config, journal, files):
    return {each.subject.id for each in subjects.chosen(config, journal, "audit", files)}


def test_what_is_looked_for_follows_from_what_a_project_is_made_of(usual, tools):
    web = names(usual, tools.journal, WEB)
    assert {"main", "single-source", "web", "api", "versions"} <= web and "ios" not in web
    assert "ios" in names(usual, tools.journal, {"App.swift": "1"})
    assert "web" not in names(usual, tools.journal, {"App.swift": "1"})


def test_a_project_with_words_of_its_own_keeps_to_them(tools):
    assert names(tools.config, tools.journal, WEB) == {"main"}


def test_they_take_turns_and_leave_out_what_is_off(usual, tools):
    journal, took = tools.journal, []
    subjects.switch(usual, journal, "audit", "dead-code", is_on=False)
    own = subjects.add(usual, journal, "audit", "Money", "Sums with floats.")
    count = len(names(usual, journal, WEB))
    for _ in range(count):
        took.append(subjects.following(usual, journal, "audit", WEB))
        journal.begin_subject("audit", took[-1])
    assert set(took[:-1]) == names(usual, journal, WEB) - {"dead-code"} and own in took
    assert took[-1] == took[0]


def test_a_removed_subject_does_not_stop_the_run_that_is_about_it(usual, tools):
    own = subjects.add(usual, tools.journal, "audit", "Money", "Sums with floats.")
    assert subjects.current(usual, tools.journal, "audit", own).focus == "Sums with floats."
    subjects.remove(usual, tools.journal, "audit", own)
    assert subjects.current(usual, tools.journal, "audit", own).id == subjects.MAIN


def test_what_is_found_in_ci_is_not_searched_by_who_audits(usual, tools):
    with pytest.raises(ConfigError, match="no such subject"):
        subjects.switch(usual, tools.journal, "audit", "pipelines", is_on=False)


def test_a_run_says_to_the_model_what_it_looks_for(tools, model):
    subjects.switch(tools.config, tools.journal, "audit", "main", is_on=False)
    assert runner.start(tools, "audit")["outcome"] == "clean"
    assert not model.tasks
    subjects.add(tools.config, tools.journal, "audit", "Money", "Sums with floats.")
    runner.start(tools, "audit")
    assert "Sums with floats." in model.tasks[0][1]
