"""Files that the owner sends along with what they say, until the session has them."""

import re
import secrets
import shutil
import time
from pathlib import Path

from touchstone.config import ConfigError

#: Bytes of one file, and days after which nobody waits for it any more.
MOST, _LONGEST = 12_000_000, 4
_TOKEN = re.compile(r"[0-9a-f]{32}")


class Sent:
    def __init__(self, folder: Path) -> None:
        self._folder = folder

    def put(self, name: str, data: bytes) -> str:
        """Gives a word under which it can be had again."""
        if not data:
            raise ConfigError("this file is empty")
        self._clear()
        token = secrets.token_hex(16)
        place = self._folder / token
        place.mkdir(parents=True, mode=0o700)
        path = place / _safe(name)
        path.write_bytes(data)
        path.chmod(0o600)
        return token

    def find(self, token: str) -> Path:
        place = self._folder / token
        if not _TOKEN.fullmatch(token) or not place.is_dir():
            raise ConfigError("a file that was sent along is not there any more; send it again")
        return next(place.iterdir())

    def _clear(self) -> None:
        if not self._folder.is_dir():
            return
        for old in self._folder.iterdir():
            if time.time() - old.stat().st_mtime > _LONGEST * 86_400:
                shutil.rmtree(old, ignore_errors=True)


def _safe(name: str) -> str:
    """A name without a way to another folder, or anything that a line of text could mistake."""
    plain = re.sub(r"[^\w.()-]+", "-", Path(name).name).strip(".-")
    return plain[-80:].lstrip(".-") or "file"
