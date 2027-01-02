"""What has to be so that this machine answers at any time, also after a restart.

`touchstone setup` puts it right, and the app shows it. Nothing here changes anything.
"""

import getpass
import shutil
import sys
from pathlib import Path
from typing import Literal

from touchstone import service, tailnet
from touchstone.command import environment, run
from touchstone.config import ConfigError
from touchstone.machine import adopted
from touchstone.records import Record

#: The service of Homebrew for the virtual machine that Docker runs in on a Mac.
COLIMA = ("brew", "services", "start", "colima")
_SETUP = "touchstone setup"


class Condition(Record):
    name: Literal["service", "awake", "tailscale", "docker", "agents", "restart"]
    #: `person`: nothing is wrong, but somebody is needed then.
    state: Literal["ok", "missing", "person"]
    #: What puts it right.
    command: str = ""


def conditions() -> tuple[Condition, ...]:
    is_mac = sys.platform == "darwin"
    has_agents = bool(adopted())
    is_kept = service.installed("serve") and service.is_current("serve")
    found = [_condition("service", is_kept)]
    if is_mac:
        found.append(_condition("awake", is_kept))
    found.append(_condition("tailscale", _is_connected(), "tailscale up"))
    if has_agents:
        command = " ".join(COLIMA) if has_colima() else _SETUP
        found.append(_condition("docker", docker_runs() and docker_returns(), command))
        found.append(
            _condition("agents", service.installed("watch") and service.is_current("watch"))
        )
    if is_mac:
        found.append(Condition(name="restart", state="person" if wants_password() else "ok"))
    else:
        found.append(_condition("restart", _lingers(), "loginctl enable-linger"))
    return tuple(found)


def has_colima() -> bool:
    return bool(shutil.which("colima") and shutil.which("brew"))


def docker_runs() -> bool:
    return bool(shutil.which("docker")) and _said("docker", "info") is not None


def docker_returns() -> bool:
    """Whether it starts with the machine. Another one than Colima is its owner's to know."""
    if sys.platform != "darwin":
        return (_said("systemctl", "is-enabled", "docker") or "").strip() == "enabled"
    agents = Path.home() / "Library" / "LaunchAgents"
    return not has_colima() or any(agents.glob("*.colima.plist"))


def wants_password() -> bool:
    """FileVault keeps a Mac locked after a restart until somebody types a password there."""
    return sys.platform == "darwin" and "is On" in (_said("fdesetup", "status") or "")


def _lingers() -> bool:
    told = _said("loginctl", "show-user", getpass.getuser(), "--property=Linger")
    return (told or "").strip() == "Linger=yes"


def _is_connected() -> bool:
    try:
        return bool(tailnet.program()) and tailnet.read().is_running
    except ConfigError, ValueError:
        return False


def _condition(name: str, is_so: bool, command: str = _SETUP) -> Condition:
    state = "ok" if is_so else "missing"
    return Condition.model_validate(
        {"name": name, "state": state, "command": "" if is_so else command}
    )


def _said(*command: str) -> str | None:
    """Nothing where it is missing or refuses."""
    try:
        told = run(
            command,
            cwd=Path.home(),
            timeout=20,
            env=environment("DBUS_SESSION_BUS_ADDRESS", "XDG_RUNTIME_DIR", "DOCKER_HOST"),
        )
    except OSError:
        return None
    return told.stdout if told.ok else None
