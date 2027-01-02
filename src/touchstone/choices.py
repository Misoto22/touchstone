"""Which model and which account work, where the owner chose so from the app.

A project says in its settings what it wants. A choice made here stands above that
until it is taken back, and is kept on this machine only.
"""

import json
import re
import threading
import tomllib
from pathlib import Path
from typing import Annotated, Any, Literal

from pydantic import Field, StringConstraints, ValidationError

from touchstone.config import Config, ConfigError, Effort, Model, Provider
from touchstone.machine import settings_directory, states_directory
from touchstone.records import Record

#: Each account has a folder of its own, in which its owner signed in with the official
#: program: `CLAUDE_CONFIG_DIR=<folder> claude auth login`. No login is read or moved.
FILE = "accounts.toml"
_KEPT = "choices.json"
#: The account this machine uses without any setting.
USUAL = "default"

Part = Literal["author", "reviewer", "scout", "spare"]
_LOCK = threading.Lock()


class Choice(Record):
    provider: Provider
    name: Annotated[str, StringConstraints(pattern=r"^[\w.:-]*$", max_length=80)] = ""
    effort: Effort = ""


class Usual(Record):
    """What a new session on one machine works with, where nothing else is asked."""

    provider: Literal["claude", "codex"] = "claude"
    name: Annotated[str, StringConstraints(pattern=r"^[\w.:-]*$", max_length=80)] = ""
    effort: Effort = ""
    mode: Literal["plan", "edits", "auto"] = "edits"


class Accounts(Record):
    """Folders by the name the owner gives each account."""

    claude: dict[Annotated[str, StringConstraints(pattern=r"^[\w-]{1,30}$")], str] = Field(
        default_factory=dict
    )


def _accounts() -> Accounts:
    path = settings_directory() / FILE
    try:
        return Accounts.model_validate(tomllib.loads(path.read_text(encoding="utf-8")))
    except FileNotFoundError:
        return Accounts()
    except (tomllib.TOMLDecodeError, ValidationError) as error:
        raise ConfigError(f"{path}: {error}") from None


def homes() -> dict[str, str]:
    """The folder of every Claude account. Empty: where the program looks by itself."""
    given = _accounts().claude.items()
    return {USUAL: ""} | {name: str(Path(folder).expanduser()) for name, folder in given}


def account() -> str:
    """The Claude account that works now."""
    name = _read().get("account", USUAL)
    return name if name in homes() else USUAL


def home() -> str:
    return homes()[account()]


def use_account(name: str) -> None:
    """From the next session on. One that goes on keeps the account it began with."""
    if name not in homes():
        raise ConfigError("there is no such account")
    with _LOCK:
        _write(_read() | {"account": name})


def called() -> dict[str, str]:
    """What the owner calls each login, as `login` names it."""
    return _read().get("names", {})


def login(provider: str, machine: str, account: str = USUAL) -> str:
    """Names a login. Each machine has its own, and this one may have several for Claude."""
    return f"{provider}/{machine}/{account}"


def call(login: str, name: str) -> None:
    """Without a name it is called as before."""
    with _LOCK:
        kept = _read()
        names = kept.setdefault("names", {})
        names.pop(login, None)
        if name:
            names[login] = name
        _write(kept)


def add_account(title: str) -> str:
    """Make room for another Claude account. Its owner signs in there afterwards."""
    taken = homes()
    name = re.sub(r"[^a-z0-9]+", "-", title.casefold()).strip("-")[:30].strip("-") or "account"
    if name in taken:
        name = next(f"{name[:26]}-{n}" for n in range(2, 99) if f"{name[:26]}-{n}" not in taken)
    kept = _accounts().claude | {name: f"~/.claude-{name}"}
    Accounts.model_validate({"claude": kept})
    path = settings_directory() / FILE
    path.parent.mkdir(parents=True, exist_ok=True)
    told = path.read_text(encoding="utf-8") if path.exists() else "[claude]\n"
    line = f'{name} = "~/.claude-{name}"\n'
    # Below the heading, so what the owner wrote stays as it is.
    fresh = re.sub(r"(?m)^\[claude\][^\n]*\n", lambda found: found[0] + line, told, count=1)
    if fresh == told or tomllib.loads(fresh).get("claude") != kept:
        raise ConfigError(f"{path}: an account cannot be added; write it there yourself")
    new = path.with_suffix(".new")
    new.write_text(fresh, encoding="utf-8")
    new.replace(path)
    return name


def usual(machine: str) -> Usual:
    try:
        return Usual.model_validate(_read().get("usual", {}).get(machine, {}))
    except ValidationError:
        return Usual()


def set_usual(machine: str, given: Usual) -> None:
    with _LOCK:
        kept = _read()
        kept.setdefault("usual", {})[machine] = given.model_dump()
        _write(kept)


def choose(repository: str, part: Part, choice: Choice | None) -> None:
    """Nothing: what the project itself says counts again."""
    with _LOCK:
        kept = _read()
        models = kept.setdefault("models", {})
        mine = models.setdefault(repository, {})
        mine.pop(part, None)
        if choice:
            mine[part] = choice.model_dump()
        _write(kept)


def chosen(repository: str) -> tuple[str, ...]:
    return tuple(_read().get("models", {}).get(repository, {}))


def applied(config: Config) -> Config:
    """The settings of a project with what was chosen here in their place."""
    models, changed = config.model, {}
    for part, kept in _read().get("models", {}).get(config.project.repository, {}).items():
        before = getattr(models, part, None) or Model()
        try:
            changed[part] = Model.model_validate(before.model_dump() | kept)
        except ValidationError:
            # Written by an earlier version. The project's own setting is the safe one.
            continue
    return config.model_copy(update={"model": models.model_copy(update=changed)})


def _read() -> dict[str, Any]:
    try:
        return json.loads((states_directory() / _KEPT).read_text(encoding="utf-8"))
    except FileNotFoundError, ValueError:
        return {}


def _write(kept: dict[str, Any]) -> None:
    path = states_directory() / _KEPT
    path.parent.mkdir(parents=True, exist_ok=True)
    new = path.with_suffix(".new")
    new.write_text(json.dumps(kept, indent=2), encoding="utf-8")
    new.replace(path)
