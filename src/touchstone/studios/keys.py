"""The keys of providers that the owner set up in the app, and where each of them answers.

On a Mac a key is in its keychain, and elsewhere in a file that only this account can read. It goes
to the provider it belongs to, and nowhere else: not to the app, a log or the audit.
"""

import json
import re
import sys
import threading
from pathlib import Path

from touchstone.command import run
from touchstone.config import ConfigError

_SERVICE = "touchstone"
_SECURITY = "/usr/bin/security"
#: Without what would end a word for `security`, or a line of a request.
_KEY = re.compile(r"[A-Za-z0-9_.:/+=~-]{8,500}")
#: What `security` says when there is no such entry.
_NONE = 44


class Keys:
    def __init__(self, folder: Path, *, in_keychain: bool = sys.platform == "darwin") -> None:
        self._folder, self._in_keychain = folder, in_keychain
        self._addresses = folder / "addresses.json"
        self._known: dict[str, str] = {}
        self._lock = threading.Lock()

    def of(self, provider: str) -> str:
        """Empty: there is none."""
        with self._lock:
            if provider not in self._known:
                self._known[provider] = self._read(provider)
            return self._known[provider]

    def put(self, provider: str, key: str) -> None:
        if not _KEY.fullmatch(key):
            raise ConfigError("this does not look like a key")
        with self._lock:
            if self._in_keychain:
                # On its input, as everybody on this machine can read how a program was started.
                line = f'add-generic-password -U -s {_SERVICE} -a {provider} -w "{key}"\n'
                done = run([_SECURITY, "-i"], cwd=Path.home(), timeout=20, stdin=line)
                if not done.ok or self._read(provider) != key:
                    raise ConfigError("the keychain did not take the key")
            else:
                self._write(self._folder / f"{provider}.key", key)
            self._known[provider] = key

    def remove(self, provider: str) -> None:
        with self._lock:
            if self._in_keychain:
                gone = ["delete-generic-password", "-s", _SERVICE, "-a", provider]
                done = run([_SECURITY, *gone], cwd=Path.home(), timeout=20)
                if not done.ok and done.code != _NONE:
                    raise ConfigError("the keychain did not give the key back")
            else:
                (self._folder / f"{provider}.key").unlink(missing_ok=True)
            self._known[provider] = ""
            addresses = self._all()
            if addresses.pop(provider, None):
                self._write(self._addresses, json.dumps(addresses))

    def address(self, provider: str) -> str:
        return self._all().get(provider, "")

    def place(self, provider: str, address: str) -> None:
        with self._lock:
            self._write(self._addresses, json.dumps(self._all() | {provider: address}))

    def _all(self) -> dict[str, str]:
        try:
            return json.loads(self._addresses.read_text(encoding="utf-8"))
        except FileNotFoundError, ValueError:
            return {}

    def _read(self, provider: str) -> str:
        if not self._in_keychain:
            try:
                return (self._folder / f"{provider}.key").read_text(encoding="utf-8")
            except FileNotFoundError:
                return ""
        find = ["find-generic-password", "-s", _SERVICE, "-a", provider, "-w"]
        done = run([_SECURITY, *find], cwd=Path.home(), timeout=20)
        return done.stdout.strip() if done.ok else ""

    def _write(self, path: Path, text: str) -> None:
        self._folder.mkdir(parents=True, exist_ok=True, mode=0o700)
        new = path.with_suffix(".new")
        new.touch(mode=0o600)
        new.chmod(0o600)
        new.write_text(text, encoding="utf-8")
        new.replace(path)
