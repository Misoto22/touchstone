from __future__ import annotations

import pytest

from touchstone.config import ConfigError, load

GOOD = """
version = 3
[project]
repository = "someone/project"
test = ["pytest", "-q"]
[engine.author]
name = "claude"
[loop.audit]
focus = "Wrong results."
"""


def read(tmp_path, text):
    path = tmp_path / "touchstone.toml"
    path.write_text(text)
    return load(path)


def test_the_short_form_is_enough(tmp_path):
    assert read(tmp_path, GOOD).project.test == ("pytest", "-q")


@pytest.mark.parametrize(
    ("change", "message"),
    [
        (("version = 3", "version = 2"), "version"),
        (('name = "claude"', 'name = "claude"\ntypo = 1'), "engine.author.typo"),
        (('test = ["pytest", "-q"]', "test = []"), "project.test"),
        (("[project]", "[project]\ntest_failed = [0]"), "tests passed"),
        (("version = 3", "version ="), "not valid TOML"),
    ],
)
def test_a_mistake_is_named(tmp_path, change, message):
    with pytest.raises(ConfigError, match=message):
        read(tmp_path, GOOD.replace(*change))


def test_a_missing_file_is_named(tmp_path):
    with pytest.raises(ConfigError, match="does not exist"):
        load(tmp_path / "touchstone.toml")
