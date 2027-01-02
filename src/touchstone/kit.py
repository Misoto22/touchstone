"""The MCP servers that all providers share, and which servers and skills are switched on where.

They are kept with the owner's settings, and every machine is brought to the same: a session that
begins from here is told of them, and the programs there know them for all others. No key is kept
here: a server names the variable that holds it, and the machine it runs on knows the value.
"""

import json
import re
import threading
from collections.abc import Mapping
from typing import Annotated, Any, Literal, Self

from pydantic import Field, StringConstraints, ValidationError, model_validator

from touchstone.config import ConfigError
from touchstone.machine import keep_setting, settings_directory
from touchstone.records import Record

_KEPT = "kit.json"
_LOCK = threading.Lock()
#: Servers of ours, whose names nobody else may take.
_OURS = ("touchstone",)
#: What looks like a key where only its name belongs.
_KEY = re.compile(
    r"(?i)(?:^|[^a-z])(?:sk|pk|rk|gh[pousr]|github_pat|glpat|xox[abprs]|lin_api|ntn|secret)[-_]\w{8,}"
    r"|[?&](?:key|token|secret|api_?key|access_token|password)=|://[^/@\s]+@|^bearer\s"
)

Variable = Annotated[str, StringConstraints(pattern=r"^[A-Za-z_][A-Za-z0-9_]{0,79}$")]
#: As both Claude Code and Codex take it.
ServerName = Annotated[str, StringConstraints(pattern=r"^[A-Za-z][A-Za-z0-9_-]{0,47}$")]
#: A folder, and never one that is hidden or elsewhere.
SkillName = Annotated[str, StringConstraints(pattern=r"^[^./\\][^/\\]{0,79}$")]
_Any = Annotated[str, StringConstraints(min_length=1, max_length=160)]


class McpServer(Record):
    """One that runs as a program on the machine of the session, or answers at an address."""

    name: ServerName
    command: Annotated[str, StringConstraints(strip_whitespace=True, max_length=400)] = ""
    args: Annotated[
        tuple[Annotated[str, StringConstraints(max_length=1_000)], ...], Field(max_length=40)
    ] = ()
    url: Annotated[str, StringConstraints(pattern=r"^(https?://[^\s]+)?$", max_length=500)] = ""
    #: Variables of the machine that the program is given.
    variables: Annotated[tuple[Variable, ...], Field(max_length=20)] = ()
    #: The variable with the token that an address wants.
    bearer: Variable | Literal[""] = ""

    @model_validator(mode="after")
    def _is_whole(self) -> Self:
        if bool(self.command) == bool(self.url):
            raise ValueError("a server has either a command or an address")
        if self.name in _OURS:
            raise ValueError("this name is taken")
        if (self.command and self.bearer) or (self.url and (self.args or self.variables)):
            raise ValueError("this does not belong to this kind of server")
        if any(_KEY.search(each) for each in (self.command, self.url, *self.args)):
            raise ValueError("a key does not belong here; name the variable that holds it")
        return self

    @property
    def wants(self) -> tuple[str, ...]:
        """The variables that it cannot do without."""
        return tuple(each for each in (*self.variables, self.bearer) if each)


class Switches(Record):
    """What somebody switched on or off. What is not named is as it was before."""

    servers: dict[_Any, bool] = Field(default_factory=dict, max_length=300)
    skills: dict[_Any, bool] = Field(default_factory=dict, max_length=1_000)

    def under(self, more: Switches) -> Switches:
        """Both, where the other one has the last word."""
        return Switches(servers=self.servers | more.servers, skills=self.skills | more.skills)


class Kit(Record):
    servers: tuple[McpServer, ...] = ()
    usual: Switches = Switches()
    projects: dict[str, Switches] = Field(default_factory=dict)

    def given(self, project: str, own: Switches | None) -> dict[str, Any]:
        """What a machine is told when a session begins. `own` is what this session alone has."""
        switches = self.usual.under(self.projects.get(project, Switches()))
        return {
            "servers": [each.model_dump(mode="json") for each in self.servers],
            "switches": switches.model_dump(mode="json"),
            "own": own.model_dump(mode="json") if own else None,
        }


class Turn(Record):
    """Switch some of them, everywhere or in one project. Without `on`: as it is elsewhere."""

    kind: Literal["servers", "skills"]
    names: Annotated[tuple[_Any, ...], Field(min_length=1, max_length=500)]
    on: bool | None = None
    project: Annotated[str, StringConstraints(max_length=100)] = ""


class Take(Record):
    """Names on one machine. What it had under them is moved aside, and never deleted."""

    machine: Annotated[str, StringConstraints(max_length=100)]
    names: Annotated[tuple[SkillName, ...], Field(min_length=1, max_length=500)]


class Change(Record):
    """One thing that the app asks for."""

    put: McpServer | None = None
    #: The name that `put` had before.
    was: ServerName | Literal[""] = ""
    remove: ServerName | Literal[""] = ""
    turn: Turn | None = None
    take: Take | None = None
    #: What this machine has of its own under these names gives way to what is kept for all.
    replace: Take | None = None
    #: Skills that are no longer kept for all.
    leave: Annotated[tuple[SkillName, ...], Field(max_length=500)] = ()
    #: Ask all machines again, and bring them to what is kept here.
    look: bool = False

    @model_validator(mode="after")
    def _is_one(self) -> Self:
        one = (self.put, self.remove, self.turn, self.take, self.replace, self.leave, self.look)
        if sum(map(bool, one)) != 1:
            raise ValueError("one thing at a time")
        return self

    @property
    def about(self) -> str:
        if self.turn:
            return ", ".join(self.turn.names)[:200]
        if named := self.take or self.replace:
            return ", ".join(named.names)[:200]
        return self.put.name if self.put else self.remove or ", ".join(self.leave)[:200] or "look"


def load() -> Kit:
    path = settings_directory() / _KEPT
    try:
        return Kit.model_validate_json(path.read_text(encoding="utf-8"))
    except FileNotFoundError:
        return Kit()
    except ValidationError as error:
        raise ConfigError(f"{path}: {error}") from None


def change(wish: Change) -> None:
    with _LOCK:
        kit = load()
        if wish.put:
            kit = _with(kit, wish.put, wish.was)
        elif wish.remove:
            kit = _without(kit, wish.remove)
        elif wish.turn:
            kit = _turned(kit, wish.turn)
        keep_setting(_KEPT, json.dumps(kit.model_dump(mode="json"), indent=2))


def _with(kit: Kit, server: McpServer, was: str) -> Kit:
    names = [each.name for each in kit.servers]
    if was and was not in names:
        raise ConfigError("there is no such server any more")
    if server.name != was and server.name in names:
        raise ConfigError("there is a server of this name already")
    if was:
        servers = tuple(server if each.name == was else each for each in kit.servers)
    else:
        servers = (*kit.servers, server)
    if was and was != server.name:
        kit = _renamed(kit, was, server.name)
    return kit.model_copy(update={"servers": servers})


def _without(kit: Kit, name: str) -> Kit:
    if name not in [each.name for each in kit.servers]:
        raise ConfigError("there is no such server any more")
    left = tuple(each for each in kit.servers if each.name != name)
    # A provider may have one of that name too, which was hidden behind this one.
    return _renamed(kit, name, "").model_copy(update={"servers": left})


def _renamed(kit: Kit, old: str, new: str) -> Kit:
    """Its switches go with it, or away."""

    def moved(all_: Switches) -> Switches:
        servers = {
            new if name == old else name: on
            for name, on in all_.servers.items()
            if new or name != old
        }
        return all_.model_copy(update={"servers": servers})

    projects = {name: moved(each) for name, each in kit.projects.items()}
    return kit.model_copy(update={"usual": moved(kit.usual), "projects": _said(projects)})


def _turned(kit: Kit, turn: Turn) -> Kit:
    before = kit.projects.get(turn.project, Switches()) if turn.project else kit.usual
    kept = {n: on for n, on in getattr(before, turn.kind).items() if n not in turn.names}
    # Everything is on that nobody switched off, so that this needs to be said in a project only.
    if turn.on is False or (turn.on and turn.project):
        kept |= dict.fromkeys(turn.names, turn.on)
    after = before.model_copy(update={turn.kind: kept})
    if not turn.project:
        return kit.model_copy(update={"usual": after})
    return kit.model_copy(update={"projects": _said(kit.projects | {turn.project: after})})


def _said(projects: Mapping[str, Switches]) -> dict[str, Switches]:
    return {name: each for name, each in projects.items() if each.servers or each.skills}
