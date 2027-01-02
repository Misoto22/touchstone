"""The sites at Cloudflare: whether they are led there, what their certificate says, and names that
lead nowhere. What a visitor can see is looked at as a visitor would, and not asked of Cloudflare.
"""

import datetime as dt
import socket
import ssl
from collections.abc import Iterable, Mapping
from typing import Any

from touchstone import cloudflare
from touchstone.records import Record

_PAGE, _PAGES, _PATIENCE = 50, 20, 6
_LED = ("A", "AAAA", "CNAME")
#: Something that always has an address, to tell a name without one from a computer without a net.
_SURE = "cloudflare.com"
#: Names that only Cloudflare itself can follow.
_INSIDE = (".cfargotunnel.com",)


class Zone(Record):
    id: str
    account: str
    name: str
    plan: str = ""
    #: `active`, or how far it is: `pending`, `moved`.
    status: str
    is_paused: bool = False


class Look(Record):
    """What was seen of one, once a day."""

    #: When the certificate that visitors get ends. None: nothing there has one.
    certificate_ends: str | None = None
    #: What is wrong with it.
    certificate_problem: str = ""
    #: Names that lead to one that does not exist, which somebody else could take.
    dangling: tuple[str, ...] = ()


def listed() -> tuple[Zone, ...]:
    found: list[Zone] = []
    for page in range(1, _PAGES + 1):
        told = cloudflare.ask("zones", "list", "--per-page", str(_PAGE), "--page", str(page))
        found += [_zone(each) for each in told]
        if len(told) < _PAGE:
            break
    return tuple(found)


def _zone(told: Mapping[str, Any]) -> Zone:
    return Zone(
        id=told["id"],
        account=(told.get("account") or {}).get("id", ""),
        name=told["name"],
        plan=(told.get("plan") or {}).get("name", "").removesuffix(" Website"),
        status=told.get("status") or "",
        is_paused=bool(told.get("paused")),
    )


def look(zone: str, name: str) -> Look:
    try:
        records = cloudflare.ask("dns", "records", "list", "--per-page", "1000", zone=zone)
    except cloudflare.Refused:
        records = []
    if not _exists(_SURE):
        raise RuntimeError("this computer finds no addresses")
    ends, problem = _certificate(_front(name, records))
    return Look(certificate_ends=ends, certificate_problem=problem, dangling=_dangling(records))


def _front(name: str, records: Iterable[Mapping[str, Any]]) -> str:
    """The name under which most visitors would come. Empty: none leads through Cloudflare."""
    led = [
        each["name"]
        for each in records
        if each.get("proxied") and each["type"] in _LED and not each["name"].startswith("*")
    ]
    return next((each for each in (name, f"www.{name}") if each in led), led[0] if led else "")


def _certificate(host: str) -> tuple[str | None, str]:
    if not host:
        return None, ""
    try:
        with (
            socket.create_connection((host, 443), timeout=_PATIENCE) as line,
            ssl.create_default_context().wrap_socket(line, server_hostname=host) as safe,
        ):
            ends = ssl.cert_time_to_seconds(str(safe.getpeercert()["notAfter"]))
    except ssl.SSLCertVerificationError as error:
        return None, error.verify_message
    except OSError, ValueError, KeyError:
        # It may just not have answered, and whether it does is told by what its visitors get.
        return None, ""
    return dt.datetime.fromtimestamp(ends, dt.UTC).isoformat(), ""


def _dangling(records: Iterable[Mapping[str, Any]]) -> tuple[str, ...]:
    led = {
        each["name"]: each["content"].rstrip(".")
        for each in records
        # Names with a line in front are for machines, and some of them lead to no address.
        if each["type"] == "CNAME" and not each["name"].startswith("_")
    }
    gone = {to for to in set(led.values()) if not to.endswith(_INSIDE) and not _exists(to)}
    return tuple(sorted(name for name, to in led.items() if to in gone))


def _exists(name: str) -> bool:
    try:
        socket.getaddrinfo(name, 443)
    except socket.gaierror as error:
        # Anything else is a server that did not answer this time.
        return error.errno != socket.EAI_NONAME
    except UnicodeError:
        return True
    return True
