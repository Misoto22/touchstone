import pytest

from touchstone.config import ConfigError, load

GOOD = """
version = 3
[project]
repository = "someone/project"
test = ["pytest", "-q"]
[sandbox]
image = "python:3.15-slim"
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
        (("[sandbox]", "[sandbox]\ntypo = 1"), "sandbox.typo"),
        (('image = "python:3.15-slim"', ""), "needs an image"),
        (('test = ["pytest", "-q"]', "test = []"), "project.test"),
        (("[project]", "[project]\ntest_failed = [0]"), "tests passed"),
        (("version = 3", "version ="), "not valid TOML"),
    ],
)
def test_a_mistake_is_named(tmp_path, change, message):
    with pytest.raises(ConfigError, match=message):
        read(tmp_path, GOOD.replace(*change))


def test_known_agents_know_what_to_look_for(tmp_path):
    loops = read(tmp_path, GOOD + "\n[loop.devops]\n[loop.docs]\nfocus = 'Mine.'\n").loop
    assert loops["devops"].source == "checks" and loops["devops"].focus
    assert loops["docs"].focus == "Mine." and loops["docs"].paths == ("*.md",)
    with pytest.raises(ConfigError, match=r"loop\.other\.focus"):
        read(tmp_path, GOOD + "\n[loop.other]\n")


def test_a_missing_file_is_named(tmp_path):
    with pytest.raises(ConfigError, match="does not exist"):
        load(tmp_path / "touchstone.toml")
