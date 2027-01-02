"""A service that keeps a command of Touchstone running, which the system starts.

Installing it is a decision about the machine. `touchstone setup` does it when its owner says
so; `--service` only prints the text.
"""

import os
import plistlib
import re
import shlex
import sys
import time
from collections.abc import Sequence
from pathlib import Path

from touchstone.command import Result, environment, run
from touchstone.config import ConfigError
from touchstone.machine import states_directory

#: Seconds before a service that failed is started again.
_PAUSE = 20
#: And that an older one may take to end.
_LEAVING = 30
_MODULE = "touchstone.cli"
#: A Mac that sleeps answers nobody. On its battery it may.
_AWAKE = ["/usr/bin/caffeinate", "-s"]
#: Not after a clean exit: `watch` stops by itself when runs keep failing.
_COMES_BACK = {"SuccessfulExit": False}


def describe(name: str, arguments: Sequence[str], log: Path) -> str:
    """A launchd agent on a Mac, a systemd user unit elsewhere, and how to install it."""
    command = [*_front(name), sys.executable, "-m", _MODULE, *arguments]
    path = os.environ.get("PATH", "/usr/bin:/bin")
    if sys.platform == "darwin":
        return _launchd(f"touchstone.{name}", command, path, log)
    return _systemd(f"touchstone-{name}", command, path)


def _front(name: str) -> list[str]:
    """What holds the port in front of `serve`, where it was built: `front/scripts/install.sh`."""
    front = states_directory() / "bin" / "touchstone-front"
    if name != "serve" or not front.exists():
        return []
    return [str(front), "--place", str(states_directory() / "front"), "--"]


def installed(name: str) -> bool:
    return _place(name).exists()


def is_current(name: str) -> bool:
    """Whether it was written as it is written today. An older one may not come back by itself."""
    front = _front(name)
    if sys.platform != "darwin":
        there = _place(name).read_text(encoding="utf-8")
        return "Restart=on-failure" in there and f"ExecStart={shlex.join(front)}" in there
    agent = plistlib.loads(_place(name).read_bytes())
    start = [*_AWAKE, *front]
    command = agent["ProgramArguments"]
    return agent.get("KeepAlive") == _COMES_BACK and command[: len(start)] == start


def renew(name: str, log: Path) -> None:
    """Write it as it is written today, for the same arguments."""
    install(name, arguments(name), log)


def arguments(name: str) -> list[str]:
    """What it was installed with, its own name first."""
    if sys.platform == "darwin":
        command = plistlib.loads(_place(name).read_bytes())["ProgramArguments"]
    else:
        lines = _place(name).read_text(encoding="utf-8").splitlines()
        line = next(each for each in lines if each.startswith("ExecStart="))
        command = shlex.split(line.partition("=")[2].replace("%%", "%"))
    return command[command.index(_MODULE) + 1 :]


def began(name: str) -> float | None:
    """When the one that runs now was started, in seconds since 1970."""
    if sys.platform == "darwin":
        told = _tell(["launchctl", "print", f"gui/{os.getuid()}/{_place(name).stem}"])
        found = re.search(r"^\s*pid = (\d+)", told.stdout, re.MULTILINE) if told.ok else None
    else:
        told = _tell(["systemctl", "--user", "show", "--property=MainPID", _place(name).stem])
        found = re.search(r"MainPID=([1-9]\d*)", told.stdout) if told.ok else None
    if not found:
        return None
    since = run(
        ["ps", "-o", "lstart=", "-p", found[1]],
        cwd=Path.home(),
        timeout=10,
        env=environment() | {"LC_ALL": "C"},
    )
    try:
        return time.mktime(time.strptime(" ".join(since.stdout.split())))
    except ValueError:
        # It ended just now.
        return None


def restart(name: str) -> None:
    """Also one that was stopped."""
    place = _place(name)
    if not place.exists():
        raise ConfigError(f"{place.stem} is not installed")
    if sys.platform != "darwin":
        _must(["systemctl", "--user", "restart", place.stem])
        return
    domain = f"gui/{os.getuid()}"
    if _tell(["launchctl", "print", f"{domain}/{place.stem}"]).ok:
        _must(["launchctl", "kickstart", "-k", f"{domain}/{place.stem}"])
    else:
        _must(["launchctl", "bootstrap", domain, str(place)])


def stop(name: str) -> None:
    """It comes back with the next start of the machine."""
    place = _place(name)
    if sys.platform == "darwin":
        _must(["launchctl", "bootout", f"gui/{os.getuid()}/{place.stem}"])
    else:
        _must(["systemctl", "--user", "stop", place.stem])


def install(name: str, arguments: Sequence[str], log: Path) -> None:
    """Write it and start it, in place of an older one."""
    place = _place(name)
    place.parent.mkdir(parents=True, exist_ok=True)
    log.parent.mkdir(parents=True, exist_ok=True)
    place.write_text(describe(name, arguments, log), encoding="utf-8")
    if sys.platform == "darwin":
        domain = f"gui/{os.getuid()}"
        # Not there the first time.
        _tell(["launchctl", "bootout", f"{domain}/{place.stem}"])
        # That returns before the old one is gone, and until then no other may begin.
        until = time.monotonic() + _LEAVING
        while _tell(["launchctl", "print", f"{domain}/{place.stem}"]).ok:
            if time.monotonic() > until:
                raise ConfigError(f"the older {place.stem} does not end")
            time.sleep(0.2)
        commands = [["launchctl", "bootstrap", domain, str(place)]]
    else:
        commands = [
            ["systemctl", "--user", "daemon-reload"],
            ["systemctl", "--user", "enable", "--now", place.stem],
            # Goes on while its owner is signed out.
            ["loginctl", "enable-linger"],
        ]
    for command in commands:
        _must(command)


def _must(command: list[str]) -> None:
    told = _tell(command)
    if not told.ok:
        raise ConfigError(f"`{shlex.join(command)}` failed: {told.tail(200)}")


def _tell(command: list[str]) -> Result:
    names = ("XDG_RUNTIME_DIR", "DBUS_SESSION_BUS_ADDRESS")
    return run(command, cwd=Path.home(), timeout=30, env=environment(*names))


def _place(name: str) -> Path:
    if sys.platform == "darwin":
        return Path.home() / "Library" / "LaunchAgents" / f"touchstone.{name}.plist"
    return Path.home() / ".config" / "systemd" / "user" / f"touchstone-{name}.service"


def _launchd(label: str, command: list[str], path: str, log: Path) -> str:
    agent = {
        "Label": label,
        "ProgramArguments": [*_AWAKE, *command],
        "EnvironmentVariables": {"PATH": path},
        "RunAtLoad": True,
        "KeepAlive": _COMES_BACK,
        "ThrottleInterval": _PAUSE,
        "StandardOutPath": str(log),
        "StandardErrorPath": str(log),
    }
    text = plistlib.dumps(agent, sort_keys=False).decode()
    note = (
        f"<!-- Save as ~/Library/LaunchAgents/{label}.plist, then:\n"
        f"     launchctl bootstrap gui/$UID ~/Library/LaunchAgents/{label}.plist -->\n"
    )
    head, _, rest = text.partition("\n")
    return f"{head}\n{note}{rest}"


def _systemd(name: str, command: list[str], path: str) -> str:
    return f"""\
# Save as ~/.config/systemd/user/{name}.service, then:
#   systemctl --user enable --now {name}
#   loginctl enable-linger    # keeps it running while you are signed out
[Unit]
Description=Touchstone

[Service]
ExecStart={shlex.join(command).replace("%", "%%")}
Environment={shlex.quote(f"PATH={path}").replace("%", "%%")}
Restart=on-failure
RestartSec={_PAUSE}

[Install]
WantedBy=default.target
"""
