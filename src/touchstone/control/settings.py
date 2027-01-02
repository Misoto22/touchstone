"""`machines.toml`, in which the owner says what the app may control. Without it, nothing."""

import tomllib
from pathlib import Path
from typing import Annotated, Literal, Self

from pydantic import Field, StringConstraints, ValidationError, model_validator

from touchstone.config import ConfigError, Effort
from touchstone.machine import settings_directory
from touchstone.records import Record, Text

FILE = "machines.toml"


class Machine(Record):
    name: Text
    #: How `ssh` reaches it. Empty: the machine that Touchstone runs on.
    host: Annotated[str, StringConstraints(pattern=r"^([\w.@][\w.@-]*)?$")] = ""
    #: Folders with checkouts there, in which sessions can begin. Empty: `~/code`.
    code: tuple[Text, ...] = ()
    #: Sessions begun from the app that may work at the same time. More of them wait.
    at_once: Annotated[int, Field(ge=1, le=50)] = 4
    #: Where ComfyUI answers, which makes pictures and films there. An address of the machine
    #: itself, such as `http://127.0.0.1:8188`, is meant as that machine says it. Empty: where it
    #: usually is.
    pictures: Annotated[str, StringConstraints(pattern=r"^(https?://[\w.:-]+)?$")] = ""
    #: The same for servers with language models. Those on their usual ports are found without it.
    models: tuple[Annotated[str, StringConstraints(pattern=r"^https?://[\w.:-]+$")], ...] = ()
    #: What is brought up to date each night without being asked, of what `machines` knows.
    automatic: tuple[Text, ...] = ()


class Ci(Record):
    """The repository in which the owner writes which machine runs the CI of what."""

    repository: Annotated[str, StringConstraints(pattern=r"^[\w.-]+/[\w.-]+$")]
    #: A table of runner labels by repository, and the runner pools of each machine.
    routes: Text = "ci/routes.yaml"
    pools: Text = "hosts/*/runner.yaml"
    #: Commands in that repository that have to pass before a change is merged.
    check: tuple[tuple[Text, ...], ...] = ()
    #: What brings a change to GitHub, with `{repository}`, and to a machine, with `{host}` and
    #: `{scope}`. Without them the app only shows it.
    apply_routes: tuple[Text, ...] = ()
    apply_pools: tuple[Text, ...] = ()
    #: The machines whose pools may be changed.
    hosts: tuple[Text, ...] = ()


class Production(Record):
    """Where a project runs, where neither GitHub nor a container says it."""

    #: What answers without a login, best a health check.
    url: Annotated[str, StringConstraints(pattern=r"^(https://[^\s]+)?$")] = ""
    #: Who runs it, or the id of one of the machines.
    host: Annotated[str, StringConstraints(max_length=60)] = ""
    #: The Docker Compose project of its containers, where it is not called after the repository.
    containers: Annotated[str, StringConstraints(max_length=120, to_lower=True)] = ""


class Deploy(Record):
    """How an image gets onto one of the machines: with `docker compose`, and no other way."""

    repository: Annotated[str, StringConstraints(pattern=r"^[\w.-]+/[\w.-]+$")]
    #: One of `[machines]`.
    machine: Text
    #: Where its compose file is there.
    folder: Annotated[str, StringConstraints(pattern=r"^/[\w./@ -]*$")]
    file: Annotated[str, StringConstraints(pattern=r"^[\w][\w./-]*$")] = "compose.yaml"
    #: Only these. Empty: all that the file has.
    services: tuple[Annotated[str, StringConstraints(pattern=r"^[\w][\w.-]*$")], ...] = ()
    environment: Text = "production"
    #: The variable by which the file takes the tag of the image, such as `APP_TAG`. Empty: it
    #: names a tag that moves, such as `latest`, and no version can be chosen.
    tag: Annotated[str, StringConstraints(pattern=r"^([A-Z][A-Z0-9_]*)?$")] = ""
    #: Whether `v1.2.0` is called `1.2.0` among the images.
    drops_v: bool = False
    #: What has to answer there afterwards, as seen from that machine.
    url: Annotated[str, StringConstraints(pattern=r"^(https?://[^\s]+)?$")] = ""
    #: Seconds until it has to be healthy.
    patience: Annotated[int, Field(ge=10, le=1800)] = 180


class Steward(Record):
    """Who reads all sessions of a project and reports. It needs `sessions`."""

    name: Text = "claude-sonnet-5-6"
    effort: Effort = "medium"
    #: Dollars that one report may cost at most, at the prices of the API.
    budget: Annotated[float, Field(gt=0, le=20)] = 1.0
    #: Whether it carries out at once what its owner asks of it in their own words. Otherwise
    #: each of its orders waits for a tap. What is only its own idea always does.
    acts: bool = False


class Speech(Record):
    """What turns speech into words, on this machine."""

    #: A Python that has `mlx-audio`.
    python: Text
    #: The folder of a model that it can hear with.
    model: Text


class Settings(Record):
    #: Folders with checkouts, whose iOS and tvOS apps can be built here.
    code: tuple[Path, ...] = ()
    #: Whether simulators may be started, touched and removed.
    simulators: bool = False
    #: Whether the app may show the screens of the Macs, and use their pointer and keys.
    screens: bool = False
    #: Whether the app may open a terminal on the machines, with all rights of the account there.
    terminals: bool = False
    #: Whether the app may read the sessions of Claude Code and Codex on the machines, and go on
    #: with them. They work with the rights of the account there, outside any sandbox of ours.
    sessions: bool = False
    #: Whether agents may write to those of other sessions: `project` lets them do so within one
    #: project, on any machine. It needs `sessions`.
    talk: Literal["off", "project"] = "off"
    #: Whether the app may see where the owner's apps stand in App Store Connect, through `asc`.
    app_store: bool = False
    #: Whether the app may see which Workers run at Cloudflare, through `cf`.
    cloudflare: bool = False
    #: The file of a Google service account that may read Search Console.
    search_account: Path | None = None
    #: Whether the app may send speech here while it is spoken, and get its words.
    dictation: Speech | None = None
    steward: Steward = Steward()
    ci: Ci | None = None
    #: By repository, as `owner/name`.
    production: dict[Text, Production] = Field(default_factory=dict)
    machines: dict[Annotated[str, StringConstraints(pattern=r"^[a-z0-9-]+$")], Machine] = Field(
        default_factory=dict
    )
    #: What the app may deploy with `docker compose`, by a name of the owner's choice.
    deploy: dict[Annotated[str, StringConstraints(pattern=r"^[a-z0-9-]+$")], Deploy] = Field(
        default_factory=dict
    )

    @model_validator(mode="after")
    def _deploys_to_what_it_has(self) -> Self:
        for name, each in self.deploy.items():
            if each.machine not in self.machines:
                raise ValueError(f"deploy.{name}: there is no machine called {each.machine}")
        return self


def load() -> Settings:
    path = settings_directory() / FILE
    try:
        return Settings.model_validate(tomllib.loads(path.read_text(encoding="utf-8")))
    except FileNotFoundError:
        return Settings()
    except (tomllib.TOMLDecodeError, ValidationError) as error:
        raise ConfigError(f"{path}: {error}") from None
