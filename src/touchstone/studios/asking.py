"""Asking a provider over HTTP with the key of its owner."""

import json
import urllib.error
import urllib.request
from typing import Any

from touchstone.config import ConfigError
from touchstone.studios.kinds import File

#: Bytes of one file at most.
_LARGEST = 400_000_000


class _Stays(urllib.request.HTTPRedirectHandler):
    """The key would go along to wherever an answer leads."""

    def redirect_request(self, *_: Any) -> None:
        return None


_OPENER = urllib.request.build_opener(_Stays)


def ask(
    url: str, *, name: str, key: str = "", body: Any = None, method: str = "", patience: float = 30
) -> Any:
    """What it answers as JSON. `key` is the whole of the header it is sent in."""
    headers = {"Content-Type": "application/json", "User-Agent": "touchstone"}
    if key:
        headers["Authorization"] = key
    data = None if body is None else json.dumps(body).encode()
    asked = urllib.request.Request(url, data=data, headers=headers, method=method or None)
    try:
        with _OPENER.open(asked, timeout=patience) as answer:
            return json.loads(answer.read(_LARGEST) or b"{}")
    except urllib.error.HTTPError as error:
        if error.code in (401, 403):
            raise ConfigError(f"{name} does not accept this key") from None
        raise ConfigError(f"{name} refused it: {_why(error.read(100_000))}") from None
    except (OSError, ValueError) as error:
        raise ConfigError(f"{name} does not answer") from error


def fetch(url: str, name: str) -> File:
    """A file it made. It lies where everybody can get it who knows the address, so without key."""
    if not url.startswith(("https://", "http://")):
        raise ConfigError(f"{name} made something that cannot be fetched")
    asked = urllib.request.Request(url, headers={"User-Agent": "touchstone"})
    try:
        with urllib.request.urlopen(asked, timeout=120) as answer:
            return answer.read(_LARGEST), answer.headers.get_content_type()
    except OSError as error:
        raise ConfigError(f"what {name} made could not be fetched") from error


def _why(body: bytes) -> str:
    try:
        told = json.loads(body)
        said = told.get("detail") or told.get("error") or told.get("message")
        if isinstance(said, list):
            said = said[0].get("msg")
        if isinstance(said, dict):
            said = said.get("message")
        return str(said)[:300] if said else "it does not say why"
    except ValueError, AttributeError, IndexError, TypeError:
        return "it does not say why"
