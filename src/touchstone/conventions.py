"""Where checkouts and worktrees lie, and how branches, commits and pull requests are written.

There is one set of rules for all projects, and a project may have rules of its own. Sessions
that are begun from the app get their place and their branch from here, and are told the rest.
What lies elsewhere already is named, and never moved: work may be going on in it.
"""

import json
import re
import threading
from collections.abc import Mapping, Sequence
from pathlib import PurePosixPath
from typing import Annotated, Any, Literal

from pydantic import AfterValidator, Field, StringConstraints, ValidationError, field_validator

from touchstone.config import ConfigError
from touchstone.machine import states_directory
from touchstone.records import Record

_KEPT = "conventions.json"
_LOCK = threading.Lock()
#: What each pattern may name. The first ones it has to, or two things would meet in one place.
_NAMES = {
    "single": (("repo",), ("root", "project")),
    "several": (("repo",), ("root", "project")),
    "worktree": (("repo", "topic"), ("root", "project", "checkout", "type", "scope")),
    "branch": (("topic",), ("type", "scope", "repo")),
    "commit": (("subject",), ("type", "scope")),
    "pull": (("subject",), ("type", "scope")),
    "session": (("type", "subject"), ("date",)),
}
#: Wide, since a plain one would end a cell of a Markdown table.
_LINE = "\N{FULLWIDTH VERTICAL LINE}"
_FIELD = re.compile(r"\{([a-z]+)\}")
_Word = Annotated[str, StringConstraints(pattern=r"^[a-z][a-z0-9-]{0,39}$")]
_Words = Annotated[str, StringConstraints(max_length=4_000)]
_Pattern = Annotated[str, StringConstraints(min_length=1, max_length=200)]


class Checks(Record):
    """What a session is stopped from, whatever it was told. Claude Code keeps to it by hooks."""

    #: Titles of commits and pull requests are as agreed.
    form: bool = True
    #: Nothing is committed on the default branch or pushed to it.
    main: bool = True
    #: Nothing is thrown away: no plain force push, no hard reset.
    lost: bool = True
    #: No key is written into a file or a command.
    secrets: bool = True
    #: Paths that stay as they are, as `infra/*`.
    closed: Annotated[
        tuple[Annotated[str, StringConstraints(min_length=1, max_length=200)], ...],
        Field(max_length=50),
    ] = ()
    #: A command that has to pass before a session ends with changes.
    before_end: Annotated[str, StringConstraints(max_length=500, pattern=r"^[^\n]*$")] = ""


class Roles(Record):
    """What the owner adds to the brief of each of our own agents."""

    author: _Words = ""
    reviewer: _Words = ""
    scout: _Words = ""
    steward: _Words = ""


class Kind(Record):
    """A category of sessions. They are few and keep a column: words of one length read best."""

    name: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=20)]
    covers: Annotated[str, StringConstraints(max_length=200)] = ""
    #: Another word that counts as the same, such as the one in another language.
    also: Annotated[str, StringConstraints(strip_whitespace=True, max_length=20)] = ""
    #: Which side of a project it is for: how it is built, or what keeps it running.
    duty: Literal["dev", "ops"] = "dev"


_KINDS = (
    Kind(name="BUILD", also="功能", covers="New capability, new endpoint, new screen"),
    Kind(name="SHAPE", also="设计", covers="Shape decided before code: architecture, interface"),
    Kind(name="PATCH", also="修复", covers="Something behaved wrongly and was corrected"),
    Kind(name="TWEAK", also="优化", covers="Was correct already; speed, cost or clarity improved"),
    Kind(
        name="SHIP",
        also="发布",
        covers="Commit, pull request, merge, tag, deploy, publish",
        duty="ops",
    ),
    Kind(name="PROBE", also="探索", covers="Tried something to find out what happens"),
    Kind(name="WRITE", also="文档", covers="README, comments, guides, changelogs"),
    Kind(
        name="AUDIT", also="审计", covers="Checked something of the owner's and reported the gaps"
    ),
    Kind(name="STUDY", also="研究", covers="Read sources outside and reported what they say"),
)


class Rules(Record):
    """`{root}` is the first folder of `code` of a machine, and `{checkout}` the main checkout."""

    #: A project of one repository, and one of several.
    single: _Pattern = "{root}/{repo}"
    several: _Pattern = "{root}/{project}/{repo}"
    worktree: _Pattern = "{root}/.worktrees/{repo}/{topic}"
    branch: _Pattern = "{type}({scope})/{topic}"
    commit: _Pattern = "{type}({scope}): {subject}"
    pull: _Pattern = "{type}({scope}): {subject}"
    session: _Pattern = _LINE.join(("{date}", "{type}", "{subject}"))
    #: What `{type}` of a session may be.
    kinds: Annotated[tuple[Kind, ...], Field(min_length=1, max_length=20)] = _KINDS
    #: Whether sessions without such a name get one from a small model. It uses the subscription.
    named: bool = True
    #: Whether a session goes to the archive by itself once its pull request is merged.
    stowed: bool = False
    types: Annotated[tuple[_Word, ...], Field(min_length=1, max_length=20)] = (
        *("feat", "fix", "perf", "refactor", "docs", "test", "build", "ci", "chore", "style"),
        "revert",
    )
    #: Whether a scope may be missing. Its brackets then go with it.
    scope: Literal["required", "optional"] = "optional"
    #: Characters of a subject at most.
    longest: Annotated[int, Field(ge=20, le=200)] = 72
    language: Annotated[str, StringConstraints(max_length=40)] = "English"
    #: The headings of a pull request, in order.
    sections: Annotated[
        tuple[Annotated[str, StringConstraints(min_length=1, max_length=60)], ...],
        Field(max_length=10),
    ] = ("What changed", "Why", "How it was checked")
    #: Anything else, in words, for every session and agent.
    more: _Words = ""
    roles: Roles = Roles()
    checks: Checks = Checks()

    @field_validator(*_NAMES)
    @classmethod
    def _is_whole(cls, value: str, info: Any) -> str:
        needed, allowed = _NAMES[info.field_name]
        named = _FIELD.findall(value)
        if set(needed) - set(named) or set(named) - {*needed, *allowed}:
            raise ValueError(f"it must name {needed}, and may name {allowed}")
        if "{" in _FIELD.sub("", value) or "}" in _FIELD.sub("", value) or "\n" in value:
            raise ValueError("a brace is open")
        if info.field_name in ("single", "several", "worktree") and (
            not value.startswith(("{root}/", "{checkout}/", "/", "~/")) or ".." in value.split("/")
        ):
            raise ValueError("a place begins with {root}, {checkout}, / or ~")
        return value

    def place(self, root: str, project: str, repo: str, *, is_alone: bool) -> str:
        """Where the main checkout of a repository lies."""
        # A folder is named like the repository, in small letters where people write it large.
        given = {"root": root.rstrip("/"), "project": slug(project), "repo": repo}
        return _fill(self.single if is_alone else self.several, given)

    def tree(self, checkout: str, root: str, project: str, repo: str, work: Work) -> str:
        given = {"root": root.rstrip("/"), "project": slug(project), "repo": repo}
        return _fill(self.worktree, given | {"checkout": checkout} | work.names())

    def name(self, repo: str, work: Work) -> str:
        """The branch."""
        return self._without_scope(self.branch, work.scope, {"repo": repo} | work.names())

    def fits(self, what: Literal["commit", "pull"], title: str) -> str:
        """Why a title is not as agreed, or nothing."""
        if not re.fullmatch(self.form(what), title):
            return "form"
        # GitHub puts the number behind the title of what it squashes.
        return "length" if len(re.sub(r" \(#\d+\)$", "", title)) > self.longest else ""

    def form(self, what: Literal["commit", "pull"]) -> str:
        """The pattern as a regular expression, which Python 3.9 reads too."""
        pattern = self.commit if what == "commit" else self.pull
        kind, scope = "|".join(map(re.escape, self.types)), r"[a-z0-9][\w./,-]*"
        # A breaking change is marked before the colon.
        made = re.escape(pattern).replace(":", "!?:", 1)
        for name, form in (("type", f"(?:{kind})"), ("scope", scope), ("subject", r"(?P<s>\S.*)")):
            made = made.replace(re.escape(f"{{{name}}}"), form)
        if self.scope == "optional":
            made = made.replace(re.escape("(") + scope + re.escape(")"), rf"(?:\({scope}\))?")
        return made

    def read(self, title: str) -> tuple[str, str] | None:
        """The category and the subject of a session that is called as agreed."""
        words = {
            word.casefold(): kind.name for kind in self.kinds for word in (kind.name, kind.also)
        }
        words.pop("", None)
        made = re.escape(self.session)
        # People type the plain line for the wide one, and put spaces around it.
        made = re.sub(rf"(?:\\ )*(?:{_LINE}|\\\|)(?:\\ )*", lambda _: rf"\s*[{_LINE}|]\s*", made)
        for name, form in (
            ("date", r"\d{4}"),
            ("type", f"(?P<kind>{'|'.join(map(re.escape, words))})"),
            ("subject", r"(?P<subject>\S.*)"),
        ):
            made = made.replace(re.escape(f"{{{name}}}"), form, 1)
        found = re.fullmatch(made, title.strip(), re.IGNORECASE)
        return (words[found["kind"].casefold()], found["subject"]) if found else None

    def guarded(self) -> dict[str, Any]:
        """The checks as `guard.py` reads them."""
        given = self.checks.model_dump(mode="json", exclude={"form"})
        if self.checks.form:
            for what in ("commit", "pull"):
                form = {"pattern": self.form(what), "shown": getattr(self, what)}
                given[what] = form | {"longest": self.longest}
        return given

    def for_role(self, role: str) -> str:
        """What is added to the brief of one of our own agents."""
        parts = [each for each in (self.more, getattr(self.roles, role)) if each]
        return "\n\n## From the owner\n\n" + "\n\n".join(parts) if parts else ""

    def told(self, branch: str = "") -> str:
        """The rules in words, for a session."""
        lines = [
            "Conventions of this project. They hold for everything you commit or open.",
            f"- Commit subject: `{self.commit}`, at most {self.longest} characters, imperative,"
            f" in {self.language}. Types: {', '.join(self.types)}. A scope is {self.scope}.",
            f"- Pull request title: `{self.pull}`, by the same rules.",
            f"- New branch: `{self.branch}`. New worktree: `{self.worktree}`.",
        ]
        if self.sections:
            heads = ", ".join(f"`## {each}`" for each in self.sections)
            lines.append(f"- Pull request body, in this order: {heads}.")
        if branch:
            lines.append(f"- You are on the branch `{branch}` already. Stay on it.")
        return "\n".join([*lines, *([self.more] if self.more else [])])

    def _without_scope(self, pattern: str, scope: str, given: Mapping[str, str]) -> str:
        return _fill(pattern if scope else pattern.replace("({scope})", ""), given)


class Work(Record):
    """What a new branch is for."""

    type: _Word = "feat"
    scope: Annotated[str, StringConstraints(pattern=r"^([a-z0-9][a-z0-9-]{0,39})?$")] = ""
    #: In any words. A branch is called after what of them it can be called after.
    topic: Annotated[str, AfterValidator(lambda words: slug(words)[:60].strip("-") or "session")]

    def names(self) -> dict[str, str]:
        return {"type": self.type, "scope": self.scope, "topic": self.topic}


class Changed(Record):
    """What the app sends. Nothing: the common rules count for that project again."""

    rules: Rules | None = None
    #: Empty: for all projects.
    project: Annotated[str, StringConstraints(max_length=100)] = ""


def slug(text: str) -> str:
    return re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-")


def of(project: str) -> Rules:
    return everywhere()[1].get(project) or everywhere()[0]


def of_repository(repository: str) -> Rules:
    """For who knows the repository alone. Its project was noted when it got rules of its own."""
    return of(_read().get("repositories", {}).get(repository, repository.rpartition("/")[2]))


def everywhere() -> tuple[Rules, dict[str, Rules]]:
    """The common rules, and those of projects that have their own."""
    kept = _read()
    own = {name: _rules(given) for name, given in kept.get("projects", {}).items()}
    return _rules(kept.get("common")), own


def change(wish: Changed, repositories: Sequence[str] = ()) -> None:
    with _LOCK:
        kept = _read()
        given = wish.rules.model_dump(mode="json") if wish.rules else None
        if wish.project:
            own = kept.setdefault("projects", {})
            own.pop(wish.project, None)
            kept.setdefault("repositories", {}).update(dict.fromkeys(repositories, wish.project))
            if given:
                own[wish.project] = given
        else:
            kept["common"] = given
        path = states_directory() / _KEPT
        path.parent.mkdir(parents=True, exist_ok=True)
        fresh = path.with_suffix(".new")
        fresh.write_text(json.dumps(kept, indent=2), encoding="utf-8")
        fresh.replace(path)


def strays(
    projects: Sequence[Mapping[str, Any]], environments: Sequence[Mapping[str, Any]]
) -> list[dict[str, str]]:
    """What is not as the rules say: folders on the machines, and titles on GitHub."""
    found = []
    for project in projects:
        rules, repositories = of(project["name"]), project["repositories"]
        names = [each["repository"].rpartition("/")[2] for each in repositories]
        for there in environments:
            for folder in there["folders"]:
                if not folder["is_main"] or folder["name"] not in names:
                    continue
                wanted = rules.place(
                    there["root"], project["name"], folder["name"], is_alone=len(names) == 1
                )
                if PurePosixPath(folder["folder"]) != PurePosixPath(wanted):
                    found.append(
                        {"project": project["name"], "kind": "checkout", "why": "place"}
                        | {"machine": there["machine"], "what": folder["folder"], "wanted": wanted}
                    )
        for each in repositories:
            along = each.get("development") or {}
            told: list[tuple[Literal["commit", "pull"], str]] = [
                ("pull", change["title"]) for change in along.get("open") or ()
            ]
            told += [
                ("commit", commit["title"])
                for commit in along.get("commits") or ()
                if not commit["title"].startswith("Merge ")
            ]
            for kind, title in told:
                if why := rules.fits(kind, title):
                    found.append(
                        {"project": project["name"], "kind": kind, "why": why, "machine": ""}
                        | {"what": title, "wanted": getattr(rules, kind)}
                    )
    return found


def _rules(given: Any) -> Rules:
    try:
        return Rules.model_validate(given) if given else Rules()
    except ValidationError as error:
        raise ConfigError(f"{states_directory() / _KEPT}: {error}") from None


def _fill(pattern: str, given: Mapping[str, str]) -> str:
    return _FIELD.sub(lambda found: given[found[1]], pattern)


def _read() -> dict[str, Any]:
    try:
        return json.loads((states_directory() / _KEPT).read_text(encoding="utf-8"))
    except FileNotFoundError, ValueError:
        return {}
