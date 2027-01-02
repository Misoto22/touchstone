"""Which repositories use which others: a package, a workflow, an image or the source.

Told by the files that ask for them on the default branch. What is asked of
somebody else is left out, since only the repositories that are shown count.
"""

import json
import re
from collections.abc import Callable, Iterable, Iterator, Mapping
from pathlib import PurePosixPath
from typing import Any, Literal

from touchstone.parts import is_aside
from touchstone.records import Record

Kind = Literal["package", "ci", "image", "source"]
#: Files that are read of one repository, those nearest to the root first, and how deep they lie.
_FILES, _DEEPEST = 40, 4
_WORKFLOW = re.compile(r"\.github/workflows/[^/]+\.ya?ml")
_WRANGLER = re.compile(r"wrangler\.(toml|jsonc?)")
#: The name of a Worker stands before those of what it uses, in TOML and in JSON with comments.
_WORKER = re.compile(r"^\s*\"?name\"?\s*[:=]\s*\"([\w-]+)\"", re.MULTILINE)
_COMPOSE = re.compile(r"(docker-)?compose\b.*\.ya?ml")
_MANIFESTS = frozenset({"Cargo.toml", "Package.swift", "package.json", "project.yml"}) | {
    "Dockerfile",
    "pyproject.toml",
}
_AT_GITHUB = r"github\.com[:/](?P<to>[\w.-]+/[\w.-]+?)(?:\.git)?(?![\w./-])"
_ADDRESS = re.compile(_AT_GITHUB)
_USES = re.compile(
    r"\buses:\s*[\"']?(?P<to>[\w.-]+/[\w.-]+)(?P<path>/[^@\s]+)?@(?P<ref>[^\s\"'#]+)"
)
_CHECKOUT = re.compile(r"^\s*repository:\s*[\"']?(?P<to>[\w.-]+/[\w.-]+)[\"']?\s*(?:#.*)?$")
_CLONE = re.compile(r"\bgit clone\b.*?" + _AT_GITHUB)
_IMAGE = re.compile(
    r"\bghcr\.io/(?P<to>[\w.-]+/[\w.-]*\w)(?P<inside>(?:/[\w.-]*\w)*)(?::(?P<tag>[\w.-]*\w))?",
    re.IGNORECASE,
)
_VERSION = re.compile(r"v?\d+(?:\.\d+)+[\w.-]*")
_COMMIT = re.compile(r"[0-9a-f]{40}")
#: How XcodeGen names the version of a package.
_KEYS = ("from", "minorVersion", "majorVersion", "exactVersion", "version", "branch", "revision")
_KEY = re.compile(rf"^(?P<indent>\s*)(?:{'|'.join(_KEYS)}):\s*[\"']?(?P<value>[^\s\"'#]+)")
_PINNED = re.compile(r"\b(?:tag|version|branch|rev)\s*=\s*\"([^\"]+)\"")
_LOCAL = ("workspace:", "file:", "link:", "portal:")


class Link(Record):
    """What a file asks for, before it is known whose that is."""

    kind: Kind
    #: The repository. Empty: whichever publishes the package of that name.
    to: str = ""
    name: str
    version: str = ""
    file: str


class Told(Record):
    """What the files of one repository say."""

    links: tuple[Link, ...] = ()
    #: npm packages it publishes.
    publishes: tuple[str, ...] = ()
    #: Workers at Cloudflare that are made from it.
    workers: tuple[str, ...] = ()


class Need(Record):
    #: Who needs it.
    repository: str
    #: The project that is needed, and its repository.
    on: str
    to: str
    kind: Kind
    name: str
    version: str = ""
    #: The latest release of that repository. Empty: it has none, or nobody knows.
    latest: str = ""
    file: str


def files(paths: Iterable[str]) -> tuple[str, ...]:
    """Those that can name another repository. Where there are too many, the most telling."""
    found = [path for path in paths if _tells(path)]

    def rank(path: str) -> tuple[bool, int, str]:
        # Nothing else says which Workers are made from it.
        return not _WRANGLER.fullmatch(PurePosixPath(path).name), path.count("/"), path

    return tuple(sorted(found, key=rank)[:_FILES])


def _tells(path: str) -> bool:
    name = PurePosixPath(path).name
    if _WORKFLOW.fullmatch(path) or path == ".gitmodules":
        return True
    is_manifest = name in _MANIFESTS or _COMPOSE.fullmatch(name) or _WRANGLER.fullmatch(name)
    return bool(is_manifest) and path.count("/") <= _DEEPEST and not is_aside(path)


def question(found: tuple[str, ...]) -> tuple[str, dict[str, str]]:
    """What GitHub is asked about these files, and its variables besides the repository."""
    variables = {f"f{at}": f"HEAD:{path}" for at, path in enumerate(found)}
    given = "".join(f", ${name}: String!" for name in variables)
    texts = " ".join(
        f"{name}: object(expression: ${name}) {{ ... on Blob {{ text }} }}" for name in variables
    )
    return (
        f"query($owner: String!, $name: String!{given}) {{\n"
        f"  repository(owner: $owner, name: $name) {{ {texts} }}\n}}",
        variables,
    )


def read(found: tuple[str, ...], answer: Mapping[str, Any]) -> Told:
    """`answer` is what GitHub says to `question`."""
    links: dict[tuple[str, str, str], Link] = {}
    publishes, workers = [], []
    for at, path in enumerate(found):
        text = (answer.get(f"f{at}") or {}).get("text") or ""
        if _WRANGLER.fullmatch(PurePosixPath(path).name):
            worker = _WORKER.search(text)
            workers += [worker[1]] if worker else []
            continue
        if PurePosixPath(path).name == "package.json":
            name, asked = _npm(path, text)
            publishes += [name] if name else []
        else:
            asked = _links(path, text)
        for link in asked:
            links.setdefault((link.kind, link.to.casefold(), link.name), link)
    return Told(links=tuple(links.values()), publishes=tuple(publishes), workers=tuple(workers))


def _links(path: str, text: str) -> Iterator[Link]:
    name = PurePosixPath(path).name
    if name == "project.yml":
        return _xcodegen(path, text)
    if name == "Package.swift":
        return _swift(path, text)
    if name.endswith(".toml"):
        return _toml(path, text)
    if name == ".gitmodules":
        return (_source(path, at["to"]) for at in _ADDRESS.finditer(text))
    return _yaml(path, text)


def _source(path: str, to: str, version: str = "") -> Link:
    return Link(kind="source", to=to, name=_plain(to), version=version, file=path)


def _package(path: str, to: str, version: str) -> Link:
    return Link(kind="package", to=to, name=_plain(to), version=version, file=path)


def _plain(repository: str) -> str:
    return repository.partition("/")[2]


def _npm(path: str, text: str) -> tuple[str, list[Link]]:
    """The package this is, if it is published, and what it needs."""
    try:
        told = json.loads(text)
        needs = told.get("dependencies", {}) | told.get("devDependencies", {})
        name = "" if told.get("private") else str(told.get("name") or "")
        links = []
        for package, version in needs.items():
            if version.startswith(_LOCAL):
                continue
            at = _ADDRESS.search(version) or re.match(
                r"(?:github:)?(?P<to>[\w.-]+/[\w.-]+)", version
            )
            links.append(
                Link(
                    kind="package",
                    to=at["to"] if at else "",
                    name=package,
                    # A catalog keeps the version in another file.
                    version=version.partition("#")[2]
                    if at
                    else ""
                    if version.startswith("catalog:")
                    else version,
                    file=path,
                )
            )
    except ValueError, AttributeError, TypeError:
        # Somebody's broken file is no reason to say nothing of the rest.
        return "", []
    return name, links


def _xcodegen(path: str, text: str) -> Iterator[Link]:
    """The version stands in a line beside the address, before or after it."""
    lines = [line for line in text.splitlines() if not line.lstrip().startswith("#")]
    for number, line in enumerate(lines):
        at = _ADDRESS.search(line)
        if not at or not line.lstrip().startswith("url:"):
            continue
        indent = len(line) - len(line.lstrip())
        around = [*_block(lines[number + 1 :], indent), *_block(lines[:number][::-1], indent)]
        found = (_KEY.match(each) for each in around)
        version = next((key["value"] for key in found if key and len(key["indent"]) == indent), "")
        yield _package(path, at["to"], version)


def _block(lines: list[str], indent: int) -> Iterator[str]:
    for line in lines:
        if line.strip() and len(line) - len(line.lstrip()) < indent:
            return
        yield line


def _swift(path: str, text: str) -> Iterator[Link]:
    code = re.sub(r"(^|\s)//.*", "", text)
    for call in re.split(r"\.package\(", code)[1:]:
        at = _ADDRESS.search(call.partition('",')[0] + '"')
        if at:
            version = re.search(r"\"([^\"]+)\"", call[at.end() + 1 :].partition("\n")[0])
            yield _package(path, at["to"], version[1] if version else "")


def _toml(path: str, text: str) -> Iterator[Link]:
    for line in text.splitlines():
        if line.lstrip().startswith("#") or not re.search(r"git\+|\bgit\s*=", line):
            continue
        if at := _ADDRESS.search(line):
            version = re.match(r"(?:\.git)?@([^\"'\s;#]+)", line[at.end("to") :])
            version = version or _PINNED.search(line)
            yield _package(path, at["to"], version[1] if version else "")


def _yaml(path: str, text: str) -> Iterator[Link]:
    for line in text.splitlines():
        if line.lstrip().startswith(("#", "description:")):
            continue
        if at := _USES.search(line):
            name = PurePosixPath(at["path"]).name if at["path"] else _plain(at["to"])
            version = _pinned(at["ref"], line[at.end() :])
            yield Link(kind="ci", to=at["to"], name=name, version=version, file=path)
        elif at := _CHECKOUT.match(line) or _CLONE.search(line):
            yield _source(path, at["to"])
        for at in _IMAGE.finditer(line):
            name = at["to"] + at["inside"]
            yield Link(kind="image", to=at["to"], name=name, version=at["tag"] or "", file=path)


def _pinned(ref: str, rest: str) -> str:
    """The version a commit has in the comment behind it, or else the commit in short."""
    if not _COMMIT.fullmatch(ref):
        return ref
    version = _VERSION.search(rest.partition("#")[2])
    return version[0] if version else ref[:7]


def needs(
    told: Mapping[str, Told], latest: Mapping[str, str], project_of: Callable[[str], str]
) -> dict[str, tuple[Need, ...]]:
    """What each repository needs of the others in `told`."""
    known = {name.casefold(): name for name in told}
    publisher: dict[str, str] = {}
    for name in sorted(told):
        for package in told[name].publishes:
            publisher.setdefault(package, name)
    found = {}
    for name, each in told.items():
        made: dict[tuple[str, str, str], Need] = {}
        for link in each.links:
            to = known.get(link.to.casefold(), "") if link.to else publisher.get(link.name, "")
            if to and to != name:
                need = Need(
                    repository=name,
                    on=project_of(to),
                    to=to,
                    kind=link.kind,
                    name=link.name,
                    version=link.version,
                    latest=latest.get(to, ""),
                    file=link.file,
                )
                made.setdefault((to, link.kind, link.name), need)
        found[name] = tuple(made.values())
    return found
