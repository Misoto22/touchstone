"""What Tailscale says about this machine and the owner's others, and sharing the service there.

The program is asked, which keeps the login. Nobody else is told an address.
"""

import json
import re
import shutil
from pathlib import Path
from typing import Any

from touchstone.command import environment, run
from touchstone.config import ConfigError
from touchstone.records import Record

#: The app on a Mac brings the program along without putting it on the path.
_APP = Path("/Applications/Tailscale.app/Contents/MacOS/Tailscale")
#: Where `tailscale serve` may answer with a certificate.
_DOORS = (443, 8443, 10000)
_PONG = re.compile(r"via (\S+) in (\d+(?:\.\d+)?)ms")


class Peer(Record):
    name: str
    system: str
    is_online: bool
    addresses: tuple[str, ...] = ()
    #: The code of the relay nearest to it.
    relay: str = ""


class Tailnet(Record):
    is_running: bool
    #: Whose account this machine is signed in with.
    login: str
    #: Its name for the owner's other devices.
    address: str
    #: Whether it may have a certificate, without which nothing can be shared.
    has_certificate: bool
    here: Peer
    peers: tuple[Peer, ...] = ()


class Region(Record):
    name: str
    latitude: float
    longitude: float


class Route(Record):
    """How this machine reaches another."""

    milliseconds: float
    #: Through the relay with this code. Empty: straight.
    relay: str = ""


def program() -> str:
    """Empty where it is not installed."""
    return shutil.which("tailscale") or (str(_APP) if _APP.exists() else "")


def read() -> Tailnet:
    told = json.loads(_ask("status", "--json"))
    own = told.get("Self") or {}
    users = told.get("User") or {}
    return Tailnet(
        is_running=told.get("BackendState") == "Running",
        login=(users.get(str(own.get("UserID"))) or {}).get("LoginName", ""),
        address=(own.get("DNSName") or "").rstrip("."),
        has_certificate=bool(told.get("CertDomains")),
        here=_peer(own),
        # Exit nodes that belong to somebody else say no system.
        peers=tuple(_peer(each) for each in (told.get("Peer") or {}).values() if each.get("OS")),
    )


def regions() -> dict[str, Region]:
    """Where the relays stand, by code."""
    told = json.loads(_ask("debug", "derp-map"))
    return {
        each["RegionCode"]: Region(
            name=each["RegionName"],
            latitude=each.get("Latitude", 0),
            longitude=each.get("Longitude", 0),
        )
        for each in (told.get("Regions") or {}).values()
    }


def route(address: str) -> Route | None:
    """Sends one small message there and back. Nothing where no answer comes."""
    # The first goes through a relay often, while a straight way is looked for.
    told = run(
        [program(), "ping", "--c", "3", "--timeout", "3s", "--until-direct", address],
        cwd=Path.home(),
        timeout=15,
        env=_environment(),
    )
    found = _PONG.findall(told.stdout)
    if not found:
        return None
    way, took = found[-1]
    relay = re.fullmatch(r"DERP\((\w+)\)", way)
    return Route(milliseconds=float(took), relay=relay[1] if relay else "")


def shared(port: int) -> str:
    """The address under which that port is shared already, or empty."""
    for host, target in _shares().items():
        if target.rstrip("/") in (f"http://127.0.0.1:{port}", f"http://localhost:{port}"):
            return _address(host)
    return ""


def share(port: int) -> str:
    """Share it with the owner's devices, beside whatever is shared already. Not the internet."""
    taken = {int(host.rpartition(":")[2]) for host in _shares()}
    free = next((door for door in _DOORS if door not in taken), None)
    if free is None:
        raise ConfigError("`tailscale serve` shares something on every port it may use")
    _ask("serve", "--bg", f"--https={free}", str(port), patience=40)
    address = shared(port)
    if not address:
        raise ConfigError("Tailscale did not share it: see `tailscale serve status`")
    return address


def _environment() -> dict[str, str]:
    # Without a terminal around it, the program of the Mac app would open its window instead.
    return environment() | {"TAILSCALE_BE_CLI": "1"}


def _shares() -> dict[str, str]:
    """What each address leads to. Empty where it is files or a text."""
    told = json.loads(_ask("serve", "status", "--json") or "{}") or {}
    return {
        host: ((web.get("Handlers") or {}).get("/") or {}).get("Proxy", "")
        for host, web in (told.get("Web") or {}).items()
    }


def _address(host: str) -> str:
    return f"https://{host.removesuffix(':443')}"


def _peer(told: dict[str, Any]) -> Peer:
    return Peer(
        name=(told.get("DNSName") or told.get("HostName") or "").partition(".")[0],
        system=told.get("OS") or "",
        is_online=bool(told.get("Online")),
        addresses=tuple(told.get("TailscaleIPs") or ()),
        relay=told.get("Relay") or "",
    )


def _ask(*words: str, patience: float = 20) -> str:
    found = program()
    if not found:
        raise ConfigError("Tailscale is not installed")
    told = run([found, *words], cwd=Path.home(), timeout=patience, env=_environment())
    if not told.ok:
        # Where sharing is not allowed yet, it prints the page to allow it on and waits.
        raise ConfigError(f"Tailscale: {(told.stderr or told.stdout).strip()[-300:]}")
    return told.stdout
