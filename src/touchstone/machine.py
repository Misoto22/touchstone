"""What this machine keeps for the projects it works on: settings, state and checkouts.

A project says in its own `touchstone.toml` what may happen to it. For one that has
none, the owner of this machine can keep the same file here instead.
"""

import os
import re
from functools import lru_cache
from pathlib import Path

from touchstone.command import run
from touchstone.config import FILE, Config, ConfigError, load

_CHECKOUT = "checkout"


def state_directory(config: Config) -> Path:
    override = os.environ.get("TOUCHSTONE_STATE")
    return Path(override) if override else _state(config.project.repository)


def settings_for(repository: str) -> Path:
    """The file for a project that has none of its own."""
    return settings_directory() / f"{_plain(repository)}.toml"


def checkout_for(repository: str) -> Path:
    """Where a project that was adopted is checked out, apart from anybody's own work."""
    return _state(repository) / _CHECKOUT


def log_for(command: str) -> Path:
    """Where a service that is about all projects writes."""
    return states_directory() / f"{command}.log"


def adopted() -> tuple[Path, ...]:
    """The checkouts of all projects that were adopted."""
    return tuple(sorted(states_directory().glob(f"*/{_CHECKOUT}")))


def hosted(root: Path) -> str:
    """Its name on GitHub, or empty."""
    try:
        changed = (root / ".git" / "config").stat().st_mtime_ns
    except OSError:
        # A worktree, or no repository: Git knows where to look.
        changed = -1
    return _hosted(root) if changed < 0 else _hosted_since(root, changed)


@lru_cache(maxsize=200)
def _hosted_since(root: Path, changed: int) -> str:
    """The phone asks for it every second, and it hardly ever becomes another one."""
    return _hosted(root)


def _hosted(root: Path) -> str:
    origin = run(["git", "remote", "get-url", "origin"], cwd=root).stdout.strip()
    found = re.search(r"github\.com[:/]([\w.-]+/[\w.-]+?)(?:\.git)?/?$", origin)
    return found[1] if found else ""


def configuration(root: Path) -> Config:
    """The project's own file, or else the one kept here for it."""
    own = root / FILE
    name = "" if own.exists() else hosted(root)
    kept = settings_for(name) if name else own
    if not kept.exists():
        return load(own)
    config = load(kept)
    if name and config.project.repository != name:
        raise ConfigError(f"{kept}: it is about {config.project.repository}, not {name}")
    return config


def _plain(repository: str) -> str:
    return repository.replace("/", "--")


def settings_directory() -> Path:
    """Where the owner of this machine keeps what is about it."""
    home = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config")
    return home / "touchstone"


#: The owner may keep that folder in a repository of their own, and some files in it hold keys.
_SHAREABLE = """# Only what holds no key. Name here what else you want to keep.
/*
!/.gitignore
!/*.toml
!/kit.json
!/conventions.json
!/skills/
!/workflows/
"""


def keep_setting(name: str, text: str) -> None:
    """Writes a file of the owner's settings, all of it or nothing."""
    folder = settings_directory()
    folder.mkdir(parents=True, exist_ok=True)
    if not (folder / ".gitignore").exists():
        (folder / ".gitignore").write_text(_SHAREABLE, encoding="utf-8")
    fresh = folder / f"{name}.new"
    fresh.write_text(text, encoding="utf-8")
    fresh.replace(folder / name)


def states_directory() -> Path:
    home = Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local" / "state")
    return home / "touchstone"


def _state(repository: str) -> Path:
    return states_directory() / _plain(repository)
