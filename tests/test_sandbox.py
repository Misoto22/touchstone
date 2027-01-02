"""The container's limits, checked from inside one. Needs docker and a local image."""

import os
import shutil
import subprocess
import tempfile
from pathlib import Path

import pytest

from touchstone.config import Sandbox as Settings
from touchstone.sandbox import Sandbox, SandboxError

IMAGE = os.environ.get("TOUCHSTONE_TEST_IMAGE", "")
needs_docker = pytest.mark.skipif(
    not IMAGE or not shutil.which("docker"), reason="set TOUCHSTONE_TEST_IMAGE to a local image"
)


@pytest.fixture
def tree():
    # Not pytest's own directory, which docker on a Mac may be unable to mount.
    with tempfile.TemporaryDirectory(prefix=".sandbox-", dir=Path(__file__).parent) as place:
        (Path(place) / "tree/.git").mkdir(parents=True)
        (Path(place) / "private").write_text("private")
        yield Path(place) / "tree"


@pytest.fixture
def shell(tree):
    def run(script, **options):
        return Sandbox(Settings(image=IMAGE)).run(
            ["sh", "-c", script], tree=tree, **{"timeout": 60, **options}
        )

    return run


@needs_docker
def test_work_stays_in_the_tree_and_belongs_to_us(shell, tree):
    assert shell("echo hello > made && id -u").stdout.strip() == str(os.getuid())
    assert (tree / "made").read_text() == "hello\n"
    assert not shell("echo x > .git/hooks").ok, "Git's files are read-only"
    assert not shell(f"cat {tree.parent}/private").ok


@needs_docker
def test_no_network_no_secret_no_privilege(shell, monkeypatch):
    monkeypatch.setenv("CLAUDE_CODE_OAUTH_TOKEN", "secret-value")
    assert "secret-value" not in shell("env").stdout
    assert shell("ls /sys/class/net").stdout.split() == ["lo"]
    assert "CapEff:\t0000000000000000" in shell("cat /proc/self/status").stdout
    assert "NoNewPrivs:\t1" in shell("cat /proc/self/status").stdout


@needs_docker
def test_a_command_that_takes_too_long_leaves_no_container(shell, tree):
    result = shell("sleep 60", timeout=3)
    assert result.timed_out
    mine = f"label=touchstone.tree={tree.resolve()}"
    left = subprocess.run(
        ["docker", "ps", "--quiet", "--filter", mine], capture_output=True, text=True
    )
    assert left.stdout == ""


@needs_docker
def test_what_a_killed_session_left_running_is_stopped(tree):
    """Here the client dies and nobody stops its container, as when a session is killed."""
    sandbox = Sandbox(Settings(image=IMAGE, environment={"CI": "1"}))
    options = [*sandbox._options(tree, setup=False), IMAGE]
    subprocess.run(["docker", "run", "--rm", "--detach", *options, "sleep", "60"], check=True)
    count = ["docker", "ps", "--quiet", "--filter", f"label=touchstone.tree={tree.resolve()}"]
    assert subprocess.run(count, capture_output=True, text=True).stdout
    sandbox.clear(tree.parent)
    assert subprocess.run(count, capture_output=True, text=True).stdout == ""


@needs_docker
def test_the_exit_code_is_the_commands_own(shell):
    assert shell("exit 127").code == 127
    assert shell("exit 3").code == 3


@needs_docker
def test_a_tree_the_daemon_cannot_see_is_an_error_not_an_empty_project(tree):
    shutil.rmtree(tree / ".git")
    with pytest.raises(SandboxError, match="did not start"):
        Sandbox(Settings(image=IMAGE)).run(["true"], tree=tree, timeout=60)


@needs_docker
def test_an_image_that_is_not_here_is_an_error_of_ours(tree):
    sandbox = Sandbox(Settings(image="touchstone.invalid/none:1"))
    assert "docker pull" in sandbox.check()
    with pytest.raises(SandboxError, match="did not start"):
        sandbox.run(["true"], tree=tree, timeout=60)


@needs_docker
def test_a_setup_begins_with_what_an_earlier_one_downloaded_and_cannot_add_to_it(tree):
    sandbox = Sandbox(Settings(image=IMAGE))
    names = [f"some--project-{number}" for number in range(3)]

    def setup(script, name):
        return sandbox.run(
            ["sh", "-c", script], tree=tree, timeout=60, setup=True, warm=name
        ).stdout.strip()

    def keep(name, *scripts):
        commands = [["sh", "-c", script] for script in scripts]
        sandbox.warm(commands, tree=tree, name=name, timeout=60)

    try:
        keep(names[0], "echo one > ~/one", "cat ~/one > ~/two")
        assert sandbox.is_warm(names[0])
        assert setup("cat ~/two; echo bad > ~/two", names[0]) == "one"
        assert setup("cat ~/two", names[0]) == "one"
        assert sandbox.run(["sh", "-c", "cat ~/two"], tree=tree, timeout=60).code == 1
        keep(names[1], "true")
        assert sandbox.is_warm(names[1]) and not sandbox.is_warm(names[0])
        label = f"label=touchstone-warm={names[1].rpartition('-')[0]}"
        # What no container uses is removed by a clean-up of the machine.
        subprocess.run(["docker", "image", "prune", "--all", "--force", "--filter", label])
        assert sandbox.is_warm(names[1])
        keep(names[2], "true", "false")
        assert not sandbox.is_warm(names[2])
    finally:
        held = [
            "docker",
            "ps",
            "--all",
            "--quiet",
            "--filter",
            "label=touchstone-warm=some--project",
        ]
        for box in subprocess.run(held, capture_output=True, text=True).stdout.split():
            subprocess.run(["docker", "rm", "--force", box], capture_output=True)
        for name in names:
            subprocess.run(
                ["docker", "image", "rm", f"touchstone-warm:{name}"], capture_output=True
            )
