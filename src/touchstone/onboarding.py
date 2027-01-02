"""Writing a first configuration, and checking that everything a run needs is there."""

import tomllib
from collections.abc import Callable
from functools import partial
from pathlib import Path

from touchstone import choices, providers
from touchstone.command import run
from touchstone.config import FILE, ConfigError, Models
from touchstone.engines.claude import Claude
from touchstone.forge import ForgeError, GitHub
from touchstone.machine import hosted
from touchstone.permissions import Action
from touchstone.sandbox import Sandbox
from touchstone.steps.tools import Tools

#: How a project is recognised, and how its tests usually run. The first match wins.
_KINDS = (
    (
        "uv.lock",
        "ghcr.io/astral-sh/uv:python3.15-trixie-slim",
        'setup = [["uv", "sync", "--frozen"]]\ntest = ["uv", "run", "--no-sync", "pytest", "-q"]',
    ),
    (
        "package-lock.json",
        "node:26-trixie-slim",
        'setup = [["npm", "ci"]]\ntest = ["npm", "test", "--"]',
    ),
    ("", "python:3.15-slim", 'test = ["python", "-m", "unittest"]'),
)
_TEMPLATE = """\
# Touchstone. Every setting is described in the README.
version = 3

[project]
repository = "{repository}"
branch = "{branch}"
{commands}
test_paths = ["tests/"]

# The project's own code runs in this image, without the network and without
# any credential. What `setup` installs has to land inside the repository.
[sandbox]
image = "{image}"

# Which login of the `claude` CLI pays: "subscription" or "api-key".
[model]
login = "subscription"
max_usage = 0.8

# What models and programs may do; `touchstone permissions` shows all of it.
# Only a person at a terminal can approve or close. With decides = "nobody", no change
# waits for that: what passes every check goes on, and the rest is thrown away.
[permissions]
decides = "{decides}"
approver_level = "write"
# "merge" lets `watch` merge what needs no decision, once its checks have passed.
unattended = [{unattended}]
mcp = ["read"]
app = [{app}]     # "task" sets tasks from the phone

[permissions.files]
secret = []        # never shown to a model, besides .env, keys and the like
readonly = []      # a change here is thrown away
protected = []     # a change here always goes to a person

# The agents: audit, security, docs and devops know what to look for. Any other
# name needs a `focus` in your own words.
[loop.audit]
[loop.security]
[loop.docs]

# Mends checks that fail on the default branch. A change to a workflow waits for you.
[loop.devops]
"""


def write(root: Path) -> Path:
    path = root / FILE
    if path.exists():
        raise ConfigError(f"{path} exists already")
    name = hosted(root)
    if not name:
        raise ConfigError("the remote `origin` is not a GitHub repository")
    path.write_text(settings(root, name), encoding="utf-8")
    return path


def settings(
    root: Path,
    name: str,
    *,
    unattended: tuple[Action, ...] = ("rehearse", "publish"),
    app: tuple[Action, ...] = ("read",),
    decides: str = "person",
) -> str:
    """A configuration for the project in `root`, guessed from the files it has."""
    head = run(["git", "symbolic-ref", "--short", "refs/remotes/origin/HEAD"], cwd=root)
    branch = head.stdout.strip().removeprefix("origin/") if head.ok else "main"
    _, image, commands = next(kind for kind in _KINDS if not kind[0] or (root / kind[0]).exists())
    if (root / "uv.lock").exists() and _has_dev_extra(root):
        commands = commands.replace('"--frozen"', '"--frozen", "--extra", "dev"')
    return _TEMPLATE.format(
        repository=name,
        branch=branch,
        commands=commands,
        image=image,
        decides=decides,
        unattended=_listed(unattended),
        app=_listed(app),
    )


def _has_dev_extra(root: Path) -> bool:
    """Whether the tools for its tests are an extra, which `uv sync` leaves out unasked."""
    try:
        project = tomllib.loads((root / "pyproject.toml").read_text(encoding="utf-8"))
        return "dev" in project["project"]["optional-dependencies"]
    except OSError, ValueError, KeyError, TypeError:
        return False


def _listed(names: tuple[str, ...]) -> str:
    return ", ".join(f'"{name}"' for name in names)


def problems(tools: Tools) -> list[tuple[str, str]]:
    """Each thing a run depends on, and what is wrong with it. Costs no model call."""
    config = tools.config
    checks = {
        **_engines(choices.applied(config).model),
        "sandbox": Sandbox(config.sandbox).check,
        "github": GitHub(config.project.repository, config.project.branch).check,
        "approval": lambda: _approval(tools),
        "embeddings": tools.memory.check,
    }
    return [(name, check()) for name, check in checks.items()]


def _engines(models: Models) -> dict[str, Callable[[], str]]:
    """The programs of the models that work here."""
    used = {
        each.provider
        for each in (models.author, models.reviewer, models.scout, models.spare)
        if each
    }

    def signed_in(provider: str) -> str:
        try:
            providers.standing(provider)
        except providers.Unread as error:
            return str(error)
        return ""

    found = {name: partial(signed_in, name) for name in sorted(used - {"claude"})}
    return ({"claude": Claude(models).check} if "claude" in used else {}) | found


def _approval(tools: Tools) -> str:
    """Whether the account signed in here could decide about a change."""
    try:
        login = tools.forge.login()
        return tools.config.permissions.why_not_approver(login, tools.forge.level(login))
    except ForgeError as error:
        return str(error)
