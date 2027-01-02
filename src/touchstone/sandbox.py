"""Where the project's own code runs: setup, tests and checks.

That code is untrusted. A model may have written part of it a minute ago. It
runs in a container without the network, without a credential, and with nothing
of this machine but the one tree it works on.
"""

import os
import secrets
from collections.abc import Sequence
from pathlib import Path

from touchstone.command import Result, environment, run
from touchstone.config import Sandbox as Settings

#: Docker uses these when the container or its command did not start. A project's
#: command can return them too, so docker's own message decides.
_UNCERTAIN = (125, 126, 127)
_INSIDE = "/work"
_LABEL = "touchstone.tree"
#: Images that hold what a project's setup downloaded, with the project as their label.
_WARM = "touchstone-warm"
#: Where setup has its home. Unlike `/tmp` it is part of the container, so it can be kept.
_KEPT_HOME = "/var/tmp"
#: How the docker client finds its daemon.
CLIENT = ("DOCKER_HOST", "DOCKER_CONTEXT", "DOCKER_CONFIG", "XDG_RUNTIME_DIR")


class SandboxError(RuntimeError):
    """The sandbox itself does not work, which says nothing about the project."""


class Sandbox:
    def __init__(self, settings: Settings) -> None:
        self._settings = settings

    def run(
        self,
        argv: Sequence[str],
        *,
        tree: Path,
        timeout: float,
        setup: bool = False,
        warm: str = "",
    ) -> Result:
        """Run one of the project's commands in `tree`.

        A setup begins with what the setup of the same name in `warm` downloaded.
        """
        if self._settings.kind == "host":
            return run(
                argv, cwd=tree, timeout=timeout, env=environment() | self._settings.environment
            )
        name = f"touchstone-{secrets.token_hex(6)}"
        options = self._options(tree, setup=setup)
        image = _tag(warm) if setup and warm and self._has(_tag(warm)) else self._settings.image
        result = run(
            ["docker", "run", "--rm", "--name", name, *options, image, *argv],
            cwd=tree,
            timeout=timeout,
            env=_client(),
        )
        if result.timed_out:
            # Killing the client leaves its container running.
            run(["docker", "kill", name], cwd=tree, timeout=30, env=_client())
        elif result.code in _UNCERTAIN and result.stderr.startswith("docker: "):
            raise SandboxError(f"the sandbox did not start: {result.tail()}")
        return result

    def warm(
        self, commands: Sequence[Sequence[str]], *, tree: Path, name: str, timeout: float
    ) -> None:
        """Keep what the setup downloads as an image called `name`, and drop older ones.

        `tree` has to be the project as it is on the remote. Later setups run on
        copies of the image that are thrown away, so a change that a model wrote
        cannot leave anything in it. A failure keeps nothing: the setup that
        follows meets it again and can say so.
        """
        project = name.rpartition("-")[0]
        image = self._settings.image
        for command in commands:
            box = f"touchstone-{secrets.token_hex(6)}"
            options = self._options(tree, setup=True)
            start = ["docker", "run", "--name", box, *options, image, *command]
            keep = ["docker", "commit", "--change", f"LABEL {_WARM}={project}", box, _tag(name)]
            try:
                is_kept = (
                    run(start, cwd=tree, timeout=timeout, env=_client()).ok
                    and run(keep, cwd=tree, timeout=timeout, env=_client()).ok
                )
            finally:
                run(["docker", "rm", "--force", box], cwd=tree, timeout=60, env=_client())
            if not is_kept:
                # Half of it would pass for all of it.
                run(["docker", "image", "rm", _tag(name)], cwd=tree, env=_client())
                return
            image = _tag(name)
        # An image that no container uses goes with the next clean-up of the machine, and with it
        # all that was downloaded. So one holds it that never runs.
        label = f"{_WARM}={project}"
        holders = run(
            ["docker", "ps", "--all", "--quiet", "--filter", f"label={label}"],
            cwd=tree,
            env=_client(),
        ).stdout.split()
        run(
            ["docker", "create", "--pull=never", "--network=none", image, "true"],
            cwd=tree,
            env=_client(),
        )
        if holders:
            run(["docker", "rm", "--force", *holders], cwd=tree, env=_client())
        listed = ["docker", "image", "ls", "--filter", f"label={label}"]
        kept = run([*listed, "--format", "{{.Repository}}:{{.Tag}}"], cwd=tree, env=_client())
        for old in set(kept.stdout.split()) - {_tag(name)}:
            run(["docker", "image", "rm", old], cwd=tree, env=_client())

    def is_warm(self, name: str) -> bool:
        """Whether there is nothing that `warm` could do."""
        return self._settings.kind != "docker" or self._has(_tag(name))

    def _has(self, image: str) -> bool:
        return run(["docker", "image", "inspect", image], cwd=Path.cwd(), env=_client()).ok

    def clear(self, place: Path) -> None:
        """Stop what still runs in trees under `place`, after whoever started it is gone."""
        if self._settings.kind != "docker":
            return
        form = f'{{{{.ID}}}} {{{{.Label "{_LABEL}"}}}}'
        command = ["docker", "ps", "--filter", f"label={_LABEL}", "--format", form]
        listed = run(command, cwd=place, timeout=30, env=_client())
        root = place.resolve()
        left = []
        for line in listed.stdout.splitlines():
            container, _, tree = line.partition(" ")
            if Path(tree).is_relative_to(root):
                left.append(container)
        if left:
            run(["docker", "kill", *left], cwd=place, timeout=60, env=_client())

    def check(self) -> str:
        """Why the sandbox cannot be used, or nothing."""
        if self._settings.kind != "docker":
            return ""
        here = Path.cwd()
        if not run(["docker", "version"], cwd=here, timeout=30, env=_client()).ok:
            return "docker is not running"
        image = self._settings.image
        if not self._has(image):
            return f"the image {image} is not here; run `docker pull {image}`"
        return ""

    def _options(self, tree: Path, *, setup: bool) -> list[str]:
        root = tree.resolve()
        network = setup and self._settings.setup_network
        return [
            "--init",
            "--pull=never",
            f"--network={'bridge' if network else 'none'}",
            "--cap-drop=ALL",
            "--security-opt=no-new-privileges",
            "--pids-limit=512",
            f"--memory={self._settings.memory}",
            f"--cpus={self._settings.cpus:g}",
            f"--user={os.getuid()}:{os.getgid()}",
            "--tmpfs=/tmp:exec,mode=1777",
            f"--env=HOME={_KEPT_HOME if setup else '/tmp'}",
            *(f"--env={name}={value}" for name, value in self._settings.environment.items()),
            f"--label={_LABEL}={root}",
            # `--mount` fails when the daemon cannot see the path. `--volume` would
            # show the project as an empty directory, and every test as failing.
            f"--mount=type=bind,source={root},target={_INSIDE}",
            # A hook or filter planted here would run as us.
            f"--mount=type=bind,source={root / '.git'},target={_INSIDE}/.git,readonly",
            f"--workdir={_INSIDE}",
            "--entrypoint=",
        ]


def _tag(name: str) -> str:
    return f"{_WARM}:{name}"


def _client() -> dict[str, str]:
    """What the docker client needs to find its daemon. The container gets none of it."""
    return environment(*CLIENT)
