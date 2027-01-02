"""Taking on a project of GitHub with settings kept on this machine, not in the project."""

from touchstone import onboarding
from touchstone.command import run
from touchstone.config import FILE, ConfigError
from touchstone.machine import checkout_for, hosted, settings_for
from touchstone.permissions import Action
from touchstone.steps.soundness import unsound
from touchstone.steps.tools import Tools

#: Seconds that the first copy of a project may take.
_CLONE = 900


def adopt(name: str, *, merges: bool = False, alone: bool = False) -> str:
    """Keep a checkout and a configuration of it here. Done twice, it changes nothing.

    Returns where its settings are. A file of the project itself goes before ours.
    """
    root = checkout_for(name)
    if not root.exists():
        root.parent.mkdir(parents=True, exist_ok=True)
        address = f"https://github.com/{name}.git"
        cloned = run(
            ["git", "clone", "--quiet", address, str(root)], cwd=root.parent, timeout=_CLONE
        )
        if not cloned.ok:
            raise ConfigError(f"{name} could not be cloned: {cloned.tail()}")
    if hosted(root) != name:
        raise ConfigError(f"{root} is a checkout of something else")
    if (root / FILE).exists():
        return str(root / FILE)
    kept = settings_for(name)
    if not kept.exists():
        unattended: tuple[Action, ...] = (
            "rehearse",
            "publish",
            *(("merge",) if merges or alone else ()),
        )
        text = onboarding.settings(
            root,
            name,
            unattended=unattended,
            app=("read", "task"),
            decides="nobody" if alone else "person",
        )
        kept.parent.mkdir(parents=True, exist_ok=True)
        kept.write_text(text, encoding="utf-8")
    return str(kept)


def trial(tools: Tools) -> str:
    """Why the project's own tests do not pass in the sandbox as it is now, or nothing."""
    return unsound(tools, tools.workspace.fetch())
