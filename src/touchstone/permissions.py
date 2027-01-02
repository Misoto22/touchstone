"""Who may do what: models with files and tools, people and programs with runs.

There are built-in rules that no configuration can loosen. `[permissions]` adds
to them. Nothing here does anything; the places that act ask first.
"""

from collections.abc import Iterable
from fnmatch import fnmatchcase
from pathlib import PurePosixPath
from typing import Annotated, Literal, get_args

from pydantic import Field, model_validator

from touchstone.records import Candidate, Record, Text

Role = Literal["scout", "author", "reviewer"]
#: How a request arrives. `terminal` means that a person sits there, `app` is the phone.
Channel = Literal["terminal", "unattended", "mcp", "app"]
#: A rehearsal does everything but publish. A real run needs `publish`. `task` sets
#: work for `watch`, which then needs its own right to publish.
#: `merge` is for changes that need nobody's decision, once their checks have passed.
Action = Literal["read", "task", "rehearse", "publish", "merge", "approve", "close"]
#: GitHub's permissions on a repository, the weakest first.
Level = Literal["read", "triage", "write", "maintain", "admin"]

READING = ("list_files", "search", "read_file")
#: The tools of each role. A role can lose some of them, and never gains any.
TOOLS: dict[Role, tuple[str, ...]] = {
    "scout": (*READING, "recall", "report_suspects"),
    "author": (
        *READING,
        "recall",
        "edit_file",
        "write_file",
        "run_tests",
        "report_fix",
        "report_nothing",
    ),
    "reviewer": (*READING, "report_verdict"),
}
#: Decisions are for people. A program that may not ask anybody makes none: see `decides`.
PERSONAL: tuple[Action, ...] = ("approve", "close")

#: Files that hold credentials by convention, except their examples. No model
#: reads or changes them.
SECRET = (
    ".env*",
    ".netrc",
    ".npmrc",
    ".pypirc",
    "*.key",
    "*.p12",
    "*.pem",
    "credentials*",
    "id_ed25519*",
    "id_rsa*",
)
SECRET_EXAMPLES = (".env.example", ".env.sample", ".env.template")
#: Files whose change can alter who may do what, or what is stored. Models may
#: change them, and a person always looks.
PROTECTED = (
    "**/.github/",
    "**/migrations/",
    "**/schema/",
    ".gitattributes",
    ".gitmodules",
    "AGENTS.md",
    "CLAUDE.md",
    "CODEOWNERS",
    "touchstone.toml",
    *SECRET,
)
#: How Git's patches announce a symbolic link and a nested repository.
_ODD_MODES = (" 120000", " 160000")


class PermissionDenied(RuntimeError):
    """Somebody asked for something they may not do. The message says why."""


class FileRules(Record):
    """Patterns: `dir/` is everything below it, `*.ext` any file of that name, `a/b*` a path."""

    #: No model reads or changes these, besides the built-in list.
    secret: tuple[Text, ...] = ()
    #: Models may read these, and a change to one is thrown away.
    readonly: tuple[Text, ...] = ()
    #: When given, models may change these and nothing else.
    writable: tuple[Text, ...] = ()
    #: A change here always goes to a person, besides the built-in list.
    protected: tuple[Text, ...] = ()

    def is_secret(self, path: str) -> bool:
        name = PurePosixPath(path).name.casefold()
        built_in = name not in SECRET_EXAMPLES and matches(path, SECRET)
        return built_in or matches(path, self.secret)

    def why_not_read(self, path: str) -> str:
        """Why no model may read this path, or nothing."""
        if ".git" in PurePosixPath(path.casefold()).parts:
            return "Git's own files are not part of the work"
        return f"{path} may hold a credential" if self.is_secret(path) else ""

    def why_not_change(self, path: str) -> str:
        """Why no model may change this path, or nothing."""
        if matches(path, self.readonly):
            return f"{path} is read-only"
        if self.writable and not matches(path, self.writable):
            return f"{path} is not among the files that may be changed"
        return self.why_not_read(path)

    def is_protected(self, path: str) -> bool:
        return matches(path, PROTECTED) or matches(path, self.protected)

    def violations(self, candidate: Candidate) -> tuple[str, ...]:
        """What a change does that no model may do.

        Asked of the finished change, since the project's tests run with the
        model's code and can write what the editing tools refuse.
        """
        found = [why for path in candidate.paths if (why := self.why_not_change(path))]
        for line in candidate.patch.splitlines():
            # Every line of a file's content starts with a space, `+` or `-`.
            if line.startswith(("new file mode", "new mode", "index ")) and line.endswith(
                _ODD_MODES
            ):
                found.append("it adds a symbolic link or a nested repository")
                break
        return tuple(found)


class RoleRules(Record):
    #: Tools this role has to do without.
    deny: tuple[Text, ...] = ()


class Permissions(Record):
    files: FileRules = FileRules()
    scout: RoleRules = RoleRules()
    author: RoleRules = RoleRules()
    reviewer: RoleRules = RoleRules()
    #: With `nobody`, no change waits for a decision. What its tests, the checks and the
    #: reviewer let through goes on, whatever it touches, and the rest is thrown away.
    decides: Literal["person", "nobody"] = "person"
    #: GitHub accounts that may approve and close. Empty: everybody at `approver_level`.
    approvers: tuple[Text, ...] = ()
    #: What an approver needs to be allowed to do on GitHub, at least.
    approver_level: Literal["write", "maintain", "admin"] = "write"
    #: What runs without a person: `watch`, schedulers, CI.
    #: `merge` is never given by default: it can set off a deployment.
    unattended: tuple[Literal["rehearse", "publish", "merge"], ...] = ("rehearse", "publish")
    #: What another assistant may do through `touchstone mcp`.
    mcp: tuple[Literal["read", "rehearse"], ...] = ("read",)
    #: What `touchstone serve` may do for the app. Empty: it does not show this project.
    #: With `task`, whoever may look may also set tasks.
    app: tuple[Literal["read", "task"], ...] = ("read",)

    @model_validator(mode="after")
    def _only_known_tools_are_denied(self) -> Permissions:
        for role in get_args(Role):
            for name in self.of(role).deny:
                if name not in TOOLS[role]:
                    raise ValueError(f"{role} has no tool {name!r} to deny")
                if name.startswith("report_"):
                    raise ValueError(f"{role} cannot work without {name!r}")
        return self

    def of(self, role: Role) -> RoleRules:
        return getattr(self, role)

    def tools(self, role: Role) -> tuple[str, ...]:
        denied = self.of(role).deny
        return tuple(name for name in TOOLS[role] if name not in denied)

    def actions(self, channel: Channel) -> tuple[Action, ...]:
        if channel == "terminal":
            return get_args(Action)
        if channel == "unattended":
            return ("read", *self.unattended)
        return self.mcp if channel == "mcp" else self.app

    @property
    def asks_nobody(self) -> bool:
        return self.decides == "nobody"

    def why_not(self, channel: Channel, action: Action) -> str:
        """Why this action may not come this way, or nothing."""
        if action in self.actions(channel):
            return ""
        if action in PERSONAL:
            return f"only a person at a terminal may {action}"
        return f"[permissions] does not let {channel} requests {action}"

    def why_not_approver(self, login: str, level: str) -> str:
        """Why this GitHub account may not decide about a change, or nothing."""
        names = [name.casefold() for name in self.approvers]
        if names and login.casefold() not in names:
            return f"{login} is not one of the approvers"
        levels = get_args(Level)
        if level not in levels or levels.index(level) < levels.index(self.approver_level):
            return f"{login} has {level or 'no'} permission on GitHub, not {self.approver_level}"
        return ""


class Actor(Record):
    """Who asks."""

    channel: Channel
    name: Annotated[str, Field(min_length=1)]


def matches(path: str, patterns: Iterable[str]) -> bool:
    """Whether a path fits one of the patterns. Capitals make no difference.

    On a Mac they make none to the file system either, so `.ENV` opens `.env`.
    """
    path = PurePosixPath(path.casefold()).as_posix()
    return any(_fits(path, pattern.casefold()) for pattern in patterns)


def _fits(path: str, pattern: str) -> bool:
    if pattern.endswith("/"):
        if pattern.startswith("**/"):
            return pattern[3:-1] in PurePosixPath(path).parent.parts
        return path.startswith(pattern) or path == pattern[:-1]
    return fnmatchcase(path if "/" in pattern else PurePosixPath(path).name, pattern)
