"""What the app on the same Mac shows and changes about Touchstone itself.

It is a command and not a part of the service: whoever may run it could edit the files by
hand as well, and no phone reaches it. It works also while the service does not.
"""

import tomllib
from collections.abc import Callable, Mapping, Sequence
from itertools import pairwise
from pathlib import Path
from typing import Any, Literal, get_args

from pydantic import BaseModel, Field, TypeAdapter, ValidationError

from touchstone import __version__, lasting, service, setup, tailnet, tomledit
from touchstone.config import FILE, Config, ConfigError
from touchstone.control import settings
from touchstone.machine import adopted, hosted, log_for, settings_directory, settings_for
from touchstone.records import Record, Text

Service = Literal["serve", "watch"]
#: What can be put right by itself. The rest needs a person.
Repair = Literal["service", "awake", "docker", "agents", "sharing"]
#: How the file of this machine is called here. Any other name is a project.
MACHINE = "machines"


class Change(Record):
    at: tuple[Text, ...]
    #: Nothing: as if it had never been written.
    to: Any = None


class Running(Record):
    """One of the two programs that the system keeps running."""

    name: Service
    is_installed: bool = False
    is_running: bool = False
    #: Seconds since 1970.
    started: float | None = None
    #: Its settings changed after it began, and it reads them only then.
    is_behind: bool = False
    log: str
    #: By flag, each as often as it is given.
    arguments: dict[str, tuple[str, ...]] = Field(default_factory=dict)


class Kept(Record):
    """A file with settings, as it counts: what is not written has its usual value."""

    name: str
    path: str
    values: dict[str, Any] = Field(default_factory=dict)
    #: What is written there itself.
    written: dict[str, Any] = Field(default_factory=dict)
    #: It belongs to the project, and is changed with the project.
    is_own: bool = False
    problem: str = ""


class Panel(Record):
    version: str = __version__
    services: tuple[Running, ...]
    machine: Kept
    projects: tuple[Kept, ...]


class Sharing(Record):
    """How a phone gets here."""

    address: str = ""
    #: What a code for its camera says.
    link: str = ""
    login: str = ""
    #: Others of the owner that could be shown too: their name, and their system.
    peers: dict[str, str] = Field(default_factory=dict)
    problem: str = ""


def state() -> Panel:
    return Panel(
        services=tuple(_running(name) for name in get_args(Service)),
        machine=_machine(),
        projects=tuple(_project(root) for root in adopted()),
    )


def sharing() -> Sharing:
    """Asks Tailscale, which may take a moment."""
    try:
        if not tailnet.program():
            return Sharing(problem="Tailscale is not installed")
        net = tailnet.read()
        if not net.is_running:
            return Sharing(problem="Tailscale is not connected")
        address = tailnet.shared(_port())
    except (ConfigError, ValueError) as error:
        return Sharing(problem=str(error))
    return Sharing(
        address=address,
        link=setup.link(address) if address else "",
        login=net.login,
        peers={each.name: each.system for each in net.peers if each.system in ("macOS", "linux")},
    )


def conditions() -> tuple[lasting.Condition, ...]:
    return lasting.conditions()


def change(name: str, changes: Sequence[Change]) -> Kept:
    """All of them, or none when what comes out would not be valid."""
    path, model = _file(name)
    try:
        text = path.read_text(encoding="utf-8")
    except FileNotFoundError:
        text = ""
    try:
        for each in changes:
            text = tomledit.change(text, each.at, each.to)
        model.model_validate(tomllib.loads(text))
    except tomllib.TOMLDecodeError as error:
        raise ConfigError(f"{path} is not valid TOML: {error}") from None
    except ValidationError as error:
        raise ConfigError(_why(error)) from None
    path.parent.mkdir(parents=True, exist_ok=True)
    new = path.with_suffix(".new")
    new.write_text(text, encoding="utf-8")
    if path.exists():
        new.chmod(path.stat().st_mode & 0o777)
    new.replace(path)
    return _kept(name, path, model)


def start_with(
    name: Service, given: Mapping[str, Sequence[str]], check: Callable[[list[str]], Any]
) -> Running:
    """Other values for some flags of a service, which begins again with them."""
    if not service.installed(name):
        raise ConfigError(f"{name} is not installed")
    before = service.arguments(name)
    flags = _flags(before) | {flag: tuple(values) for flag, values in given.items()}
    command = [name, *(each for each in before[1:] if _is_switch(each, before))]
    for flag, values in flags.items():
        for value in values:
            command += [flag, value]
    check(command)
    if command != before:
        service.install(name, command, log_for(name))
    return _running(name)


def restart(name: Service) -> Running:
    service.restart(name)
    return _running(name)


def stop(name: Service) -> Running:
    """Until the next start of this machine, or until it is started again."""
    service.stop(name)
    return _running(name)


def repair(what: Repair) -> setup.Step:
    """One step of `touchstone setup`. That it was asked for is the yes to its question."""
    person = setup.Person(tell=lambda _: None, ask=lambda _, usual: usual, may_change=True)
    for name, parts in (("serve", ("service", "awake")), ("watch", ("agents",))):
        # Written anew, it keeps what it was started with.
        if what in parts and service.installed(name):
            service.renew(name, log_for(name))
            return setup.Step(what, "done")
    try:
        return setup.step(what, person, _port())
    except setup.Missing as error:
        raise ConfigError(str(error)) from None


def given(text: str) -> tuple[Change, ...]:
    return TypeAdapter(tuple[Change, ...]).validate_json(text)


def _running(name: Service) -> Running:
    log = str(log_for(name))
    if not service.installed(name):
        return Running(name=name, log=log)
    began = service.began(name)
    file = settings_directory() / settings.FILE
    is_behind = (
        name == "serve" and began is not None and file.exists() and file.stat().st_mtime > began
    )
    return Running(
        name=name,
        is_installed=True,
        is_running=began is not None,
        started=began,
        is_behind=is_behind,
        log=log,
        arguments=_flags(service.arguments(name)),
    )


def _flags(arguments: Sequence[str]) -> dict[str, tuple[str, ...]]:
    """The values by flag. A switch has none, and is not among them."""
    found: dict[str, tuple[str, ...]] = {}
    for flag, value in pairwise(arguments):
        if flag.startswith("--") and not value.startswith("--"):
            found[flag] = (*found.get(flag, ()), value)
    return found


def _is_switch(word: str, arguments: Sequence[str]) -> bool:
    return word.startswith("--") and word not in _flags(arguments)


def _port() -> int:
    if service.installed("serve"):
        ports = _flags(service.arguments("serve")).get("--port")
        if ports:
            return int(ports[-1])
    return setup.PORT


def _file(name: str) -> tuple[Path, type[BaseModel]]:
    if name == MACHINE:
        return settings_directory() / settings.FILE, settings.Settings
    for root in adopted():
        if hosted(root) == name:
            if (root / FILE).exists():
                raise ConfigError(f"{name} has its own {FILE}, which is changed in the project")
            return settings_for(name), Config
    raise ConfigError(f"{name} was not adopted")


def _machine() -> Kept:
    return _kept(MACHINE, settings_directory() / settings.FILE, settings.Settings)


def _project(root: Path) -> Kept:
    name = hosted(root)
    own = root / FILE
    is_own = own.exists()
    return _kept(name, own if is_own else settings_for(name), Config, is_own=is_own)


def _kept(name: str, path: Path, model: type[BaseModel], *, is_own: bool = False) -> Kept:
    kept = Kept(name=name, path=str(path), is_own=is_own)
    try:
        written = tomllib.loads(path.read_text(encoding="utf-8")) if path.exists() else {}
        values = model.model_validate(written).model_dump(mode="json")
    except (tomllib.TOMLDecodeError, OSError) as error:
        return kept.model_copy(update={"problem": str(error)})
    except ValidationError as error:
        return kept.model_copy(update={"problem": _why(error)})
    return kept.model_copy(update={"values": values, "written": written})


def _why(error: ValidationError) -> str:
    first = error.errors()[0]
    where = ".".join(str(part) for part in first["loc"])
    return f"{where}: {first['msg']}" if where else first["msg"]
