"""What each agent looks for, one subject at a time.

A project is not searched for everything at once: a session that looks for
accessibility reads other files, in another way, than one that looks for races.
Which subjects there are follows from the files a project has. Its owner
switches them off, or adds some, in the app; that is kept with the state.
"""

import re
import secrets
from collections.abc import Mapping
from dataclasses import dataclass

from touchstone.config import LOOPS, Config, ConfigError
from touchstone.coverage import relevant
from touchstone.journal import Journal
from touchstone.permissions import matches
from touchstone.records import Record, Text

#: The subject that a loop's own `focus` names.
MAIN = "main"
_MOST = 12
_WEB = ("*.tsx", "*.jsx", "*.vue", "*.svelte", "*.astro")
_MANIFESTS = (
    *("pyproject.toml", "package.json", "Cargo.toml", "go.mod", "Dockerfile", "*.Dockerfile"),
    *(".python-version", ".node-version", ".nvmrc", "project.yml", "Package.swift"),
    *("docker-compose*.yml", "compose*.yml", "compose*.yaml", ".github/workflows/*"),
)


class Subject(Record):
    id: Text
    title: Text
    #: In the words given to the models.
    focus: Text
    #: The files it is about, as patterns. Empty: all code outside the tests.
    paths: tuple[Text, ...] = ()
    #: It is about a project only if one of these is there. Empty: it always is.
    needs: tuple[Text, ...] = ()


@dataclass(frozen=True, slots=True)
class Chosen:
    subject: Subject
    is_on: bool
    #: Written by the owner, who can also remove it.
    is_own: bool = False


def _made(id_: str, title: str, focus: str, *paths: str, needs: tuple[str, ...] = ()) -> Subject:
    return Subject(id=id_, title=title, focus=focus, paths=paths, needs=needs or paths)


CATALOG: dict[str, tuple[Subject, ...]] = {
    "audit": (
        _made(
            "single-source",
            "Single source of truth",
            "One fact kept in several places that already differ, or will with the next change:"
            " a limit, an address, a version, a name, a rule or a default. Give it one owner that"
            " the others read, or a check that fails when they differ.",
        ),
        _made(
            "versions",
            "Versions",
            "Runtimes, base images, actions and tools whose pins disagree with each other, are no"
            " longer maintained, or float where the project pins. What only needs a newer package"
            " is done elsewhere, by pull requests of an updater.",
            *_MANIFESTS,
        ),
        _made(
            "failures",
            "Failure handling",
            "Errors that are swallowed or told wrongly, calls without a time limit, retries"
            " without an end, and work that is left half done when a step fails.",
        ),
        _made(
            "concurrency",
            "Concurrency",
            "Races, transactions that do not cover what belongs together, shared state that two"
            " tasks change, and work that happens twice when it is asked for twice.",
            *("*.py", "*.go", "*.rs", "*.swift", "*.ts"),
        ),
        _made(
            "database",
            "Database",
            "Queries that return wrong or missing rows, one query for each row, filters without"
            " an index, migrations that lose data or cannot run twice, and models that do not"
            " match the schema.",
            *("*.sql", "*migrations/*", "*repositor*.py", "*models*.py", "*schema.prisma"),
        ),
        _made(
            "api",
            "API contract",
            "Answers, fields, status codes and errors of an interface that differ from what its"
            " callers or its description expect, and input that is not checked at the edge.",
            *("*api*.py", "*route*.py", "*route*.ts", "*openapi*", "*client*.swift", "*client*.ts"),
        ),
        _made(
            "web",
            "Web interface",
            "Pages without a state for loading, for nothing and for failure, controls that a"
            " keyboard or a screen reader cannot use, layouts that break on a phone, and state"
            " that goes stale after a change.",
            *_WEB,
        ),
        _made(
            "ios",
            "iOS app",
            "Work on the main thread, views that show old state, tasks that are not cancelled,"
            " missing labels for VoiceOver, text that does not grow with Dynamic Type, and"
            " strings that are not localized.",
            "*.swift",
        ),
        _made(
            "performance",
            "Performance",
            "Work repeated for every item or every render, data that is loaded whole where a part"
            " is enough, and growth without a limit. Say what it costs, and how you know.",
        ),
        _made(
            "dead-code",
            "Dead code",
            "Code, settings, flags and files that nothing uses any more, and compatibility paths"
            " whose reason is gone. Show that nothing reaches it, by name or by reflection.",
        ),
    ),
    "security": (
        _made(
            "access",
            "Access control",
            "Handlers, jobs and tools that act without checking who asks or whether the thing is"
            " theirs, and checks that can be passed by leaving something out.",
        ),
        _made(
            "secrets",
            "Secrets",
            "Credentials, tokens and personal data that reach logs, errors, answers, URLs, build"
            " output or files that are committed.",
        ),
        _made(
            "pipelines",
            "CI and containers",
            "Workflows that run what strangers wrote with a token or a secret, permissions wider"
            " than a job needs, actions not pinned to a commit, and containers that run as root"
            " or open more than they serve.",
            *(".github/workflows/*", "Dockerfile", "*.Dockerfile", "*compose*.y*ml", "infra/*"),
        ),
    ),
    "docs": (),
}
_TITLES = {"audit": "Correctness", "security": "Input from outside", "docs": "Docs match the code"}


def chosen(config: Config, journal: Journal, loop: str, files: Mapping[str, str]) -> list[Chosen]:
    """The subjects of a loop that are about a project with these files."""
    each = config.loop[loop]
    if each.source != "code":
        return []
    main = _main(config, loop)
    # A project that gave a loop a focus of its own meant that one.
    is_plain = each.focus == LOOPS.get(loop, {}).get("focus")
    offered = [main, *(CATALOG.get(loop, ()) if is_plain else ())]
    kept = journal.subjects(loop)
    found = [
        Chosen(subject, kept[subject.id].is_on if subject.id in kept else True)
        for subject in offered
        if not subject.needs or any(matches(path, subject.needs) for path in files)
    ]
    own = [
        Chosen(Subject(id=id_, title=row.title, focus=row.focus), row.is_on, is_own=True)
        for id_, row in kept.items()
        if row.focus
    ]
    return found + own


def _main(config: Config, loop: str) -> Subject:
    each = config.loop[loop]
    return Subject(id=MAIN, title=_TITLES.get(loop, loop), focus=each.focus, paths=each.paths)


def current(config: Config, journal: Journal, loop: str, id_: str) -> Subject:
    """What a run is about. One begun before its subject was removed goes on with the main one."""
    everything = {each.subject.id: each.subject for each in chosen(config, journal, loop, _Any())}
    return everything.get(id_) or _main(config, loop)


def following(config: Config, journal: Journal, loop: str, files: Mapping[str, str]) -> str:
    """The subject whose turn it is: the one that waited longest. Empty: all are switched off."""
    on = [each.subject.id for each in chosen(config, journal, loop, files) if each.is_on]
    kept = journal.subjects(loop)
    return min(on, key=lambda id_: kept[id_].begun if id_ in kept else "", default="")


def key(loop: str, subject: str) -> str:
    """Under which name coverage keeps what was searched for it."""
    return loop if subject in ("", MAIN) else f"{loop}/{subject}"


def scope(config: Config, subject: Subject, files: Mapping[str, str]) -> dict[str, str]:
    """The files that have to be searched for a subject."""
    return relevant(files, subject.paths, config.project.test_paths, config.permissions.files)


def switch(config: Config, journal: Journal, loop: str, id_: str, *, is_on: bool) -> None:
    _known_loop(config, loop)
    if id_ not in {each.subject.id for each in chosen(config, journal, loop, _Any())}:
        raise ConfigError("there is no such subject")
    journal.switch(loop, id_, is_on=is_on)


def add(config: Config, journal: Journal, loop: str, title: str, focus: str) -> str:
    _known_loop(config, loop)
    title, focus = " ".join(title.split()), focus.strip()
    if not title or not focus or len(title) > 60 or len(focus) > 1000:
        raise ConfigError("a subject needs a title and says what to look for")
    if sum(bool(row.focus) for row in journal.subjects(loop).values()) >= _MOST:
        raise ConfigError(f"an agent has room for {_MOST} subjects of your own")
    plain = re.sub(r"[^a-z0-9]+", "-", title.casefold()).strip("-")[:30]
    id_ = f"{plain or 'own'}-{secrets.token_hex(3)}"
    journal.add_subject(loop, id_, title, focus)
    return id_


def remove(config: Config, journal: Journal, loop: str, id_: str) -> bool:
    _known_loop(config, loop)
    return journal.remove_subject(loop, id_)


def _known_loop(config: Config, loop: str) -> None:
    if loop not in config.loop or config.loop[loop].source != "code":
        raise ConfigError("this agent does not search for anything")


class _Any(dict[str, str]):
    """Stands for the files where it does not matter which there are."""

    def __iter__(self):  # type: ignore[no-untyped-def]
        needed = (name for each in CATALOG.values() for subject in each for name in subject.needs)
        return (name.replace("*", "x") for name in needed)
