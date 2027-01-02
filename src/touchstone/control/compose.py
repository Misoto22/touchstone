"""An image brought onto one of the owner's machines with `docker compose`, and back if it fails.

Which machine, folder, file and services that is stands in `machines.toml`. Whoever asks names one
of these and a tag, and never a command.
"""

import re
import shlex
from collections.abc import Callable, Mapping
from importlib.resources import files

from touchstone.config import ConfigError
from touchstone.control.jobs import Job, Jobs
from touchstone.control.settings import Deploy

_TAG = re.compile(r"[A-Za-z0-9_][A-Za-z0-9_.-]{0,127}")
#: How far it is at each word that it says.
_SHARES = {"pull": 0.1, "up": 0.5, "check": 0.8, "back": 0.9}
_SAID = {
    "pull": "gets the image",
    "up": "starts it",
    "check": "looks whether it answers",
    "back": "goes back to the earlier version",
}


def begin(
    name: str,
    deploy: Deploy,
    ref: str,
    shells: Mapping[str, Callable[[str], list[str]]],
    jobs: Jobs,
) -> Job:
    """Start it, as work that can be looked at."""
    tag = ref.removeprefix("v") if deploy.drops_v else ref
    if deploy.tag and not _TAG.fullmatch(tag):
        raise ConfigError("no image can have this tag")
    shown = f"{ref} " if deploy.tag else ""
    job = Job("deploy", f"Deploy {shown}to {deploy.environment}", f"deploy {name}")
    command = shells[deploy.machine](_command(deploy, tag if deploy.tag else ""))
    if jobs.begin(job, lambda job: _carry_out(job, command)) is None:
        raise ConfigError("something is being deployed there already")
    return job


def _command(deploy: Deploy, tag: str) -> str:
    script = files(__package__).joinpath("compose.sh").read_text(encoding="utf-8")
    given = (
        deploy.folder,
        deploy.file,
        deploy.tag,
        tag,
        deploy.url,
        str(deploy.patience),
        *deploy.services,
    )
    return shlex.join(("/bin/sh", "-c", script, "deploy", *given))


def _carry_out(job: Job, command: list[str]) -> bool:
    last = ""

    def line(text: str) -> None:
        nonlocal last
        if not text.startswith("@ "):
            return
        last, _, why = text.removeprefix("@ ").partition(" ")
        job.share = _SHARES.get(last, job.share)
        job.detail = why or _SAID.get(last, "")

    job.run(command, line=line, seen=lambda text: not text.startswith("@ "))
    # What it said last counts: not every `ssh` hands over how a command ended.
    if last == "done":
        job.detail = ""
    elif last == "returned":
        job.detail = "the new version did not run, so the earlier one runs again"
    elif last != "failed":
        job.detail = "the connection was lost, so nobody knows how it ended"
    return last == "done"
