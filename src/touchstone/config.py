"""The one configuration file, validated whole before anything runs."""

from __future__ import annotations

import tomllib
from pathlib import Path
from typing import Annotated, Literal

from pydantic import Field, StringConstraints, ValidationError, model_validator

from touchstone.records import Record, Text

FILE = "touchstone.toml"
Command = Annotated[tuple[Text, ...], Field(min_length=1)]


class ConfigError(ValueError):
    """The configuration cannot mean what its author intended."""


class Project(Record):
    repository: Annotated[str, StringConstraints(pattern=r"^[\w.-]+/[\w.-]+$")]
    branch: Text = "main"
    #: Prepares a fresh checkout, such as installing locked dependencies.
    setup: tuple[Command, ...] = ()
    #: Runs the tests. Paths of test files are added to run only those.
    test: Command
    #: Where tests and their helpers live.
    test_paths: Annotated[tuple[Text, ...], Field(min_length=1)] = ("tests/",)
    #: Exit codes that mean a test failed, not that it could not run.
    test_failed: Annotated[tuple[int, ...], Field(min_length=1)] = (1,)
    #: Further commands that must pass before a change is published.
    checks: tuple[Command, ...] = ()
    #: Changes here always go to a person, besides the built-in list.
    protected: tuple[Text, ...] = ()
    timeout: Annotated[int, Field(gt=0)] = 900

    @model_validator(mode="after")
    def _zero_is_success(self) -> Project:
        if 0 in self.test_failed:
            raise ValueError("test_failed cannot contain 0, which means the tests passed")
        return self


class Engine(Record):
    name: Literal["claude", "codex"]
    model: str = ""
    effort: Literal["low", "medium", "high"] = "high"
    timeout: Annotated[int, Field(gt=0)] = 2700
    #: Dollars for one session. Only Claude can enforce it.
    budget: Annotated[float, Field(gt=0)] = 5.0


class Engines(Record):
    author: Engine
    #: The author's engine when omitted. Always a session of its own.
    reviewer: Engine | None = None


class Loop(Record):
    #: What this loop looks for, in the words given to the author.
    focus: Text


class Config(Record):
    version: Literal[3]
    project: Project
    engine: Engines
    loop: Annotated[dict[str, Loop], Field(min_length=1)]


def load(path: Path) -> Config:
    try:
        raw = tomllib.loads(path.read_text(encoding="utf-8"))
    except FileNotFoundError:
        raise ConfigError(f"{path} does not exist") from None
    except tomllib.TOMLDecodeError as error:
        raise ConfigError(f"{path} is not valid TOML: {error}") from None
    try:
        return Config.model_validate(raw)
    except ValidationError as error:
        first = error.errors()[0]
        where = ".".join(str(part) for part in first["loc"]) or "the file"
        raise ConfigError(f"{path}: {where}: {first['msg']}") from None
