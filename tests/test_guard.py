"""The checks that a session cannot talk its way around: what is stopped, and what is not."""

import json
import subprocess
import sys
from pathlib import Path

import pytest
from conftest import git

from touchstone.control import guard
from touchstone.conventions import Checks, Rules

KEY = "ghp_" + "a" * 36


@pytest.fixture
def place(tmp_path):
    origin, folder = tmp_path / "origin", tmp_path / "work"
    git(tmp_path, "init", "-q", "--bare", "-b", "main", str(origin))
    git(tmp_path, "clone", "-q", str(origin), str(folder))
    git(folder, "checkout", "-q", "-b", "main")
    git(folder, "commit", "-q", "--allow-empty", "-m", "chore: begin")
    git(folder, "push", "-q", "-u", "origin", "main")
    git(folder, "remote", "set-head", "origin", "main")
    git(folder, "checkout", "-q", "-b", "feat/door")
    return folder


def ask(place, event, tool="Bash", checks=None, **given):
    kept = place.parent / "one.checks"
    rules = Rules(checks=checks or Checks(closed=("infra/*", "LICENSE")))
    kept.write_text(json.dumps(rules.guarded()))
    said = {"hook_event_name": event, "tool_name": tool, "tool_input": given, "cwd": str(place)}
    told = subprocess.run(
        [sys.executable, guard.__file__, str(kept)],
        input=json.dumps(said),
        capture_output=True,
        text=True,
    )
    assert told.returncode in (0, 2), told.stderr
    return told.stderr.strip()


@pytest.mark.parametrize(
    "command",
    [
        "git push --force origin feat/door",
        "git push origin +feat/door",
        "cd . && git push origin main",
        "git push origin HEAD:refs/heads/main",
        "git checkout main -q; git reset --hard HEAD~1",
        "git clean -fd",
        "FOO=1 git -C . restore .",
        "gh pr create --title 'A door' --body x",
        "gh pr create --title='A door' --body x",
        f"curl -H 'Authorization: {KEY}' https://example.com",
    ],
)
def test_what_is_stopped(place, command):
    assert ask(place, "PreToolUse", command=command)


@pytest.mark.parametrize(
    "command",
    [
        "git push --force-with-lease origin feat/door",
        "git push -u origin feat/door",
        "git push",
        "git commit -m 'feat: a door'",
        "echo 'git push --force is bad'",
        "gh pr create --title 'feat(ui): a door' --body 'x'",
        "git restore --staged .",
        "export API_KEY=$OTHER; make",
        "cat <<'EOF'\nit's one quote\nEOF",
    ],
)
def test_what_goes_on(place, command):
    assert ask(place, "PreToolUse", command=command) == ""


def test_nothing_is_committed_on_the_default_branch(place):
    git(place, "checkout", "-q", "main")
    assert "Make a branch" in ask(place, "PreToolUse", command="git add . && git commit -m x")
    assert "directly" in ask(place, "PreToolUse", command="git push")
    assert ask(place, "PreToolUse", checks=Checks(main=False), command="git commit -m x") == ""


def test_a_commit_is_read_as_git_has_it(place):
    git(place, "commit", "-q", "--allow-empty", "-m", "A door")
    command = "git commit -F - <<'EOF'\nwhatever\nEOF"
    assert "Amend it: A door" in ask(place, "PostToolUse", command=command)
    git(place, "commit", "-q", "--amend", "--allow-empty", "-m", "feat(ui): add a door")
    assert ask(place, "PostToolUse", command=command) == ""


def test_closed_paths_and_secrets_are_not_written(place):
    def write(path, text="x"):
        return ask(place, "PreToolUse", "Write", file_path=str(path), content=text)

    assert "closed" in write(place / "infra" / "deep" / "main.tf")
    assert "closed" in write("LICENSE")
    assert "secret" in write(place / "a.py", KEY)
    assert write(place / "a.py") == ""


def test_the_last_check_has_to_pass_once_for_each_state(place):
    checks = Checks(before_end="test -f done || { echo no door; exit 1; }; echo x >> ../runs")
    assert "no door" in ask(place, "Stop", checks=checks)
    (place / "done").write_text("")
    assert ask(place, "Stop", checks=checks) == ask(place, "Stop", checks=checks) == ""
    assert (place.parent / "runs").read_text() == "x\n"


def test_a_check_that_breaks_is_not_passed(tmp_path):
    told = subprocess.run(
        [sys.executable, guard.__file__, str(tmp_path / "none")], input=b"{}", capture_output=True
    )
    assert told.returncode == 2


def test_it_reads_on_the_oldest_python_of_the_machines():
    old = Path("/usr/bin/python3")
    if not old.exists():
        pytest.skip("no older Python here")
    compiled = subprocess.run([old, "-c", f"compile(open({guard.__file__!r}).read(), 'g', 'exec')"])
    assert compiled.returncode == 0
