"""The one configuration file, validated whole before anything runs."""

import tomllib
from pathlib import Path
from typing import Annotated, Any, Literal

from pydantic import Field, StringConstraints, ValidationError, field_validator, model_validator

from touchstone.permissions import Permissions, Role
from touchstone.records import Record, Text

FILE = "touchstone.toml"
#: The name that runs for a person's own request go by.
REQUEST = "task"
#: And what the owner chose to bring up to date, by the number of its pull request.
UPGRADE = "upgrade"
#: What the loops of these names look for when the file does not say it.
LOOPS: dict[str, dict[str, Any]] = {
    "audit": {
        "focus": "Wrong results, lost data and unhandled failures in the core of this project."
    },
    "security": {
        "focus": "Ways for input from outside to reach files, commands, queries or data that it"
        " must not, missing checks of who asks, and secrets that leak."
    },
    "docs": {
        "focus": "Instructions, commands, settings and examples in the documents that no longer"
        " match the code.",
        "paths": ["*.md"],
    },
    "devops": {"focus": "Checks that fail on the default branch.", "source": "checks"},
}
Command = Annotated[tuple[Text, ...], Field(min_length=1)]


class ConfigError(ValueError):
    """The configuration cannot mean what its author intended."""


class Project(Record):
    repository: Annotated[str, StringConstraints(pattern=r"^[\w.-]+/[\w.-]+$")]
    branch: Text = "main"
    #: Prepares a fresh checkout, such as installing locked dependencies.
    setup: tuple[Command, ...] = ()
    #: Runs the tests. Paths of test files are added to run only those. Left out only
    #: where the sandbox is `github`.
    test: tuple[Text, ...] = ()
    #: Where tests and their helpers live.
    test_paths: Annotated[tuple[Text, ...], Field(min_length=1)] = ("tests/",)
    #: Exit codes that mean a test failed, not that it could not run.
    test_failed: Annotated[tuple[int, ...], Field(min_length=1)] = (1,)
    #: Further commands that must pass before a change is published.
    checks: tuple[Command, ...] = ()
    timeout: Annotated[int, Field(gt=0)] = 900

    @model_validator(mode="after")
    def _zero_is_success(self) -> Project:
        if 0 in self.test_failed:
            raise ValueError("test_failed cannot contain 0, which means the tests passed")
        return self


class Sandbox(Record):
    """Where the project's own code runs."""

    #: `host` has no isolation at all. It is for machines that are thrown away.
    #: `github` runs nothing here: the checks of the pull request are the only tests, as
    #: for an iOS app, which no container can build.
    kind: Literal["docker", "host", "github"] = "docker"
    image: str = ""
    memory: Text = "4g"
    cpus: Annotated[float, Field(gt=0)] = 2
    #: Whether `project.setup` may reach the network. Nothing else ever can.
    setup_network: bool = True
    #: Variables for the project's commands, such as CI = "1". Never a credential:
    #: this file is committed, and the commands run code that a model wrote.
    environment: dict[Annotated[str, StringConstraints(pattern=r"^[A-Za-z_]\w*$")], str] = Field(
        default_factory=dict
    )

    @model_validator(mode="after")
    def _docker_needs_an_image(self) -> Sandbox:
        if self.kind == "docker" and not self.image:
            raise ValueError("a docker sandbox needs an image")
        return self


class Upgrades(Record):
    """Pull requests of Dependabot, which bring packages up to date."""

    #: Merges them one by one once their checks have passed, those that close a hole first.
    automatic: bool = False
    #: Days one has to be out before it is merged by itself, in which a bad release is
    #: usually noticed. One that closes a known hole does not wait.
    rest_days: Annotated[int, Field(ge=0)] = 3


Provider = Literal["claude", "codex", "gemini", "grok"]
Effort = Literal["", "low", "medium", "high", "xhigh", "max", "ultra"]


class Model(Record):
    #: Whose program runs it.
    provider: Provider = "claude"
    #: Empty leaves the choice to the program.
    name: Annotated[str, StringConstraints(pattern=r"^[\w.:-]*$", max_length=80)] = ""
    effort: Effort = ""
    timeout: Annotated[int, Field(gt=0)] = 1800
    #: Stops a session at this price. On a subscription it is an estimate. Only `claude`
    #: can be stopped by it; the others stop at `timeout` and `calls`.
    budget: Annotated[float, Field(gt=0)] = 5.0
    #: Tool calls one session may make before it has to report.
    calls: Annotated[int, Field(gt=0)] = 120


class Models(Record):
    #: Which login pays. A run stops when the CLI would use another one.
    login: Literal["subscription", "api-key"] = "subscription"
    #: Stop once this share of a subscription window is used up.
    max_usage: Annotated[float, Field(gt=0, le=1)] = 0.8
    author: Model = Model()
    reviewer: Model = Model()
    #: Searches for suspects before the author starts. Omitted: the author searches.
    scout: Model | None = None
    #: Takes over where the subscription of the chosen provider is used up. Omitted: wait.
    spare: Model | None = None

    def of(self, role: Role) -> Model:
        return getattr(self, role) or self.author


class Limits(Record):
    #: Sessions the author gets for one finding, the first one included.
    attempts: Annotated[int, Field(ge=1, le=5)] = 3
    #: Times a run takes up one open pull request again, after checks or people object.
    follow_ups: Annotated[int, Field(ge=0, le=10)] = 3
    #: No new work while this many pull requests wait.
    open_pulls: Annotated[int, Field(ge=1)] = 3
    #: A change over either size goes to a person.
    changed_files: Annotated[int, Field(ge=1)] = 10
    changed_lines: Annotated[int, Field(ge=1)] = 400


class Memory(Record):
    #: Project documents the models can search, as glob patterns.
    documents: tuple[Text, ...] = ("AGENTS.md", "CLAUDE.md", "CONTRIBUTING.md", "docs/**/*.md")
    #: A model for search by meaning. Empty: search by words only.
    embeddings: str = ""
    #: Who computes the embeddings, by OpenAI's API. The default is a local Ollama.
    endpoint: Annotated[str, StringConstraints(pattern=r"^https?://")] = "http://localhost:11434/v1"


class Loop(Record):
    #: What this loop looks for, in the words given to the models.
    focus: Text
    #: The files it has to get through, as patterns. Empty: all code outside the tests.
    paths: tuple[Text, ...] = ()
    #: Where it finds its work: by reading the code, or from checks that fail on GitHub.
    source: Literal["code", "checks"] = "code"


class Config(Record):
    version: Literal[3]
    project: Project
    sandbox: Sandbox
    model: Models = Models()
    limits: Limits = Limits()
    upgrades: Upgrades = Upgrades()
    permissions: Permissions = Permissions()
    memory: Memory = Memory()
    loop: Annotated[dict[str, Loop], Field(min_length=1)]

    @model_validator(mode="after")
    def _something_tests_it(self) -> Config:
        if not self.project.test and self.sandbox.kind != "github":
            raise ValueError("project.test is missing")
        return self

    def find(self, name: str) -> Loop:
        """Also for a request, and for a loop that is no longer set up but has open work."""
        return self.loop.get(name) or Loop(focus="What the owner of this project asked for.")

    @field_validator("loop", mode="before")
    @classmethod
    def _known_loops(cls, given: Any) -> Any:
        if not isinstance(given, dict):
            return given
        for name in (REQUEST, UPGRADE):
            if name in given:
                raise ValueError(f"{name!r} is the name of what people ask for")
        return {
            name: LOOPS.get(name, {}) | each if isinstance(each, dict) else each
            for name, each in given.items()
        }


def load(path: Path) -> Config:
    try:
        raw = tomllib.loads(path.read_text(encoding="utf-8"))
    except FileNotFoundError:
        raise ConfigError(f"{path} does not exist; `touchstone init` writes one") from None
    except tomllib.TOMLDecodeError as error:
        raise ConfigError(f"{path} is not valid TOML: {error}") from None
    try:
        return Config.model_validate(raw)
    except ValidationError as error:
        first = error.errors()[0]
        where = ".".join(str(part) for part in first["loc"]) or "the file"
        raise ConfigError(f"{path}: {where}: {first['msg']}") from None
