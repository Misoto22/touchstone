"""The servers with models on the owner's machines: which there are, and what each holds."""

import datetime as dt
import json
import threading
import time
from collections.abc import Callable, Mapping
from concurrent.futures import ThreadPoolExecutor
from importlib.resources import files
from pathlib import Path
from typing import Any, Literal

from pydantic import ValidationError

from touchstone.command import environment, run
from touchstone.config import ConfigError
from touchstone.control.settings import Machine
from touchstone.records import Record

#: Seconds that an answer counts, and how long one is waited for. A model takes longer to load.
_FRESH, _PATIENCE, _LOADS = 8, 30, 320


class Held(Record):
    """One language model that a server has."""

    name: str
    #: `off`: the server was there, and does not answer now.
    state: Literal["loaded", "loading", "asleep", "off"]
    #: Bytes on the disk, and in memory now. 0: it does not say.
    size: float = 0
    memory: float = 0
    #: Tokens that it can keep in mind.
    context: int = 0
    #: Whether it can look at pictures.
    sees: bool = False
    #: Tokens in a second. 0: it does not say.
    speed: float = 0


class Server(Record):
    kind: str
    #: As the machine itself calls it.
    url: str
    #: Whether it takes a model into memory and out of it when it is told to.
    loads: bool = False
    unloads: bool = False
    models: tuple[Held, ...] = ()
    is_on: bool = True


class Locals(Record):
    machine: str
    name: str
    problem: str = ""
    at: str | None = None
    servers: tuple[Server, ...] = ()


class Change(Record):
    url: str
    model: str
    load: bool


class Local:
    """Asks a machine when somebody looks, and tells meanwhile what it knew."""

    def __init__(
        self, machines: Mapping[str, Machine], shells: Mapping[str, Callable[[str], list[str]]]
    ) -> None:
        self._machines, self._shells = machines, shells
        self._script = files(__package__).joinpath("servers.py").read_text(encoding="utf-8")
        self._known = {id_: Locals(machine=id_, name=each.name) for id_, each in machines.items()}
        self._asked: dict[str, float] = {}
        self._busy: dict[tuple[str, str], str] = {}
        self._lock = threading.Lock()
        self._pool = ThreadPoolExecutor(
            max_workers=max(1, len(machines)) * 2, thread_name_prefix="local"
        )

    def remember(self) -> Any:
        return {id_: each.model_dump(mode="json") for id_, each in self._known.items() if each.at}

    def restore(self, told: Any) -> None:
        for id_ in self._known.keys() & told.keys():
            self._known[id_] = Locals.model_validate(
                told[id_] | {"name": self._known[id_].name, "problem": ""}
            )

    def told(self) -> tuple[Locals, ...]:
        for id_ in self._known:
            with self._lock:
                if time.monotonic() - self._asked.get(id_, float("-inf")) < _FRESH:
                    continue
                self._asked[id_] = float("inf")
            self._pool.submit(self._ask, id_)
        return tuple(self._known.values())

    def comfy(self, machine: str) -> str:
        """Where ComfyUI was found there, as that machine says it."""
        found = (each.url for each in self._known[machine].servers if each.kind == "ComfyUI")
        return next(found, "")

    def holds(self, machine: str, model: str) -> Server:
        """The server there that has this model. Asked now, as something begins with it."""
        if machine not in self._known:
            raise ConfigError("there is no such machine")
        self._ask(machine)
        known = self._known[machine]
        if known.problem:
            raise ConfigError(known.problem)
        for server in known.servers:
            if server.is_on and any(each.name == model for each in server.models):
                return server
        raise ConfigError(f"no server on {known.name} has {model} now")

    def change(self, machine: str, wish: Change) -> None:
        """Takes a model into memory or out of it. Nobody waits for it: its state says when."""
        known = self._known.get(machine)
        server = (
            next((each for each in known.servers if each.url == wish.url), None) if known else None
        )
        if server is None or not any(each.name == wish.model for each in server.models):
            raise ConfigError("there is no such model")
        if not (server.loads if wish.load else server.unloads):
            raise ConfigError("this server does not offer that")
        what = "load" if wish.load else "unload"
        self._busy[machine, wish.model] = what
        self._pool.submit(self._change, machine, what, wish)

    def _change(self, machine: str, what: str, wish: Change) -> None:
        try:
            self._run(machine, {"what": what, "url": wish.url, "name": wish.model}, _LOADS)
        except OSError, ValueError:
            pass  # How it stands now is asked for in any case, and is the answer.
        finally:
            self._busy.pop((machine, wish.model), None)
            self._ask(machine)

    def _run(self, machine: str, told: dict[str, Any], patience: int) -> dict[str, Any]:
        given = json.dumps(json.dumps(told))
        argument = f"{self._script}\n\nprint(json.dumps(main(json.loads({given}))))\n"
        answer = run(
            self._shells[machine]('PATH="/opt/homebrew/bin:/usr/local/bin:$PATH" python3 -'),
            cwd=Path.home(),
            timeout=patience,
            env=environment("SSH_AUTH_SOCK"),
            stdin=argument,
        )
        return json.loads(answer.stdout.strip().rpartition("\n")[2])

    def _ask(self, id_: str) -> None:
        machine, before = self._machines[id_], self._known[id_]
        urls = [*machine.models, *([machine.pictures] if machine.pictures else [])]
        try:
            told = self._run(id_, {"what": "look", "urls": urls}, _PATIENCE)
            found = tuple(Server.model_validate(each) for each in told["servers"])
            self._known[id_] = before.model_copy(
                update={
                    "problem": "",
                    "at": dt.datetime.now(dt.UTC).isoformat(timespec="seconds"),
                    "servers": self._merged(id_, before.servers, found),
                }
            )
        except ValueError, ValidationError, OSError, KeyError:
            self._known[id_] = before.model_copy(update={"problem": "this machine does not answer"})
        finally:
            self._asked[id_] = time.monotonic()

    def _merged(
        self, id_: str, before: tuple[Server, ...], now: tuple[Server, ...]
    ) -> tuple[Server, ...]:
        """One that was there and is off is still told, as it is the next to be started."""
        there = {each.url for each in now}
        gone = [
            each.model_copy(
                update={
                    "is_on": False,
                    "models": tuple(
                        one.model_copy(update={"state": "off", "memory": 0, "speed": 0})
                        for one in each.models
                    ),
                }
            )
            for each in before
            if each.url not in there and each.models
        ]
        return tuple(self._loading(id_, each) for each in now) + tuple(gone)

    def _loading(self, id_: str, server: Server) -> Server:
        def state(model: Held) -> Held:
            is_coming = self._busy.get((id_, model.name)) == "load"
            return model.model_copy(update={"state": "loading"}) if is_coming else model

        return server.model_copy(update={"models": tuple(map(state, server.models))})
