"""What a repository is made of: its app, its web page, its server and the rest.

Told by the files it has. A few of them say more, such as the framework, and
GitHub says what changed last in each part.
"""

import json
import re
import tomllib
from collections import Counter
from collections.abc import Iterable, Iterator
from dataclasses import dataclass
from pathlib import PurePosixPath
from typing import Any, Literal

from touchstone.records import Record
from touchstone.workspace import under

Kind = Literal["ios", "mac", "web", "server", "core", "infra", "docs"]
#: Folders whose projects only serve another one.
_ASIDE = frozenset(
    {
        "example",
        "examples",
        "fixtures",
        "node_modules",
        "parity",
        "plugins",
        "proof",
        "scripts",
        "template",
        "templates",
        "test",
        "tests",
        "trial",
        "vendor",
    }
)
_DEEPEST = 3
#: The folders of one part that are looked at, the largest first.
_FOLDERS = 3
_WEB = re.compile(r"(next|vite|astro|nuxt|svelte)\.config\.\w+")
_INFRA = frozenset({"deploy", "infra", "ops", "terraform"})
_COMPOSE = re.compile(r"(docker-)?compose\b.*\.ya?ml")
_SOURCES = {
    "ios": {".swift"},
    "web": {".astro", ".css", ".html", ".js", ".jsx", ".svelte", ".ts", ".tsx", ".vue"},
    "server": {".go", ".js", ".py", ".ts"},
    "core": {".rs"},
}
#: What a page is made with, the most telling first.
_PAGES = (
    ("next", "Next.js"),
    ("astro", "Astro"),
    ("nuxt", "Nuxt"),
    ("@sveltejs/kit", "SvelteKit"),
    ("react", "React"),
    ("vue", "Vue"),
    ("svelte", "Svelte"),
    ("vite", "Vite"),
)
_SERVERS = (
    ("fastapi", "FastAPI"),
    ("django", "Django"),
    ("flask", "Flask"),
    ("starlette", "Starlette"),
)
_ORDER: tuple[Kind, ...] = ("ios", "mac", "web", "server", "core", "docs", "infra")


class Changed(Record):
    title: str
    at: str


class Part(Record):
    kind: Kind
    #: Where it lives. Empty: in the repository as a whole.
    folders: tuple[str, ...] = ()
    #: What it is made with, such as `Next.js 16`.
    tech: str = ""
    #: The latest commit that touched it.
    changed: Changed | None = None
    #: Packages in it with a known hole that is high or critical.
    holes: int = 0


@dataclass(frozen=True, slots=True)
class Place:
    """A part as the names of the files tell it."""

    kind: Kind
    folders: tuple[str, ...]
    #: The file that says more about it, if any.
    manifest: str = ""
    tech: str = ""


def places(paths: Iterable[str]) -> tuple[Place, ...]:
    """The parts of a repository with these files."""
    files = [path for path in paths if not is_aside(path)]
    by_folder: dict[str, set[str]] = {}
    for path in files:
        folder, _, name = path.rpartition("/")
        by_folder.setdefault(folder, set()).add(name)
    found = [
        place
        for folder in sorted(by_folder, key=lambda each: (each.count("/"), each))
        if folder.count("/") < _DEEPEST - 1
        for place in _in(folder, by_folder[folder])
    ]
    kept: list[Place] = []
    for place in found:
        # One inside another of its kind is a piece of it, except in the root, which holds all.
        home = place.folders[0]
        if not any(
            each.kind == place.kind and each.folders[0] and under(home, each.folders)
            for each in kept
        ):
            kept.append(place)
    cores = [place for place in kept if place.kind == "core"]
    whole = [place for place in kept if place.kind != "core"]
    if cores:
        folders = tuple(place.folders[0] for place in cores)
        whole.append(Place("core", folders[:_FOLDERS], tech="Rust"))
    infra = _infra(files)
    if infra:
        whole.append(infra)
    claimed = {folder for place in whole for folder in place.folders if folder}
    settled = (_settled(place, files, claimed) for place in whole)
    return tuple(sorted(settled, key=lambda place: _ORDER.index(place.kind)))


def is_aside(path: str) -> bool:
    folders = path.split("/")[:-1]
    return any(name.casefold() in _ASIDE or name.startswith((".", "_")) for name in folders)


def _in(folder: str, names: set[str]) -> Iterator[Place]:
    def at(name: str) -> str:
        return f"{folder}/{name}" if folder else name

    is_served = "Dockerfile" in names
    is_page = "package.json" in names and (
        any(_WEB.fullmatch(name) for name in names) or "index.html" in names
    )
    if "project.yml" in names:
        yield Place("ios", (folder,), at("project.yml"), "Swift")
    if is_page:
        is_docs = PurePosixPath(folder).name.startswith("docs")
        yield Place("docs" if is_docs else "web", (folder,), at("package.json"))
    elif is_served and "package.json" in names:
        yield Place("server", (folder,), at("package.json"), "Node.js")
    if is_served and "pyproject.toml" in names:
        yield Place("server", (folder,), at("pyproject.toml"), "Python")
    if is_served and "go.mod" in names:
        yield Place("server", (folder,), tech="Go")
    if "Cargo.toml" in names:
        yield Place("core", (folder,))


def _infra(files: list[str]) -> Place | None:
    found: Counter[str] = Counter()
    has_terraform = False
    for path in files:
        top, _, rest = path.partition("/")
        is_terraform = path.endswith(".tf")
        if rest and (is_terraform or (top in _INFRA and _COMPOSE.fullmatch(path.split("/")[-1]))):
            found[top] += 1
            has_terraform |= is_terraform
    if not found:
        return None
    folders = tuple(name for name, _ in found.most_common(_FOLDERS))
    return Place("infra", folders, tech="Terraform" if has_terraform else "Docker")


def _settled(place: Place, files: list[str], claimed: set[str]) -> Place:
    """A part in the root has the folders that hold its sources and are no other part's."""
    if place.folders[0]:
        return place
    sources = _SOURCES.get("ios" if place.kind == "mac" else place.kind, set())
    counted = Counter(
        path.split("/")[0]
        for path in files
        if "/" in path
        and PurePosixPath(path).suffix in sources
        and not under(path, tuple(claimed))
        and path.split("/")[0] not in _INFRA
    )
    folders = tuple(name for name, _ in counted.most_common(_FOLDERS))
    return Place(place.kind, ("", *folders), place.manifest, place.tech)


def question(found: tuple[Place, ...]) -> tuple[str, dict[str, str]]:
    """What GitHub is asked about the parts, and its variables besides the repository."""
    variables: dict[str, str] = {}
    files, past = [], []
    for at, place in enumerate(found):
        if place.manifest:
            variables[f"m{at}"] = f"HEAD:{place.manifest}"
            files.append(f"m{at}: object(expression: $m{at}) {{ ... on Blob {{ text }} }}")
        for number, folder in enumerate(_looked_at(place)):
            name = f"p{at}_{number}"
            variables[name] = folder
            past.append(
                f"{name}: history(first: 3, path: ${name}) {{ nodes {{ message committedDate }} }}"
            )
    given = "".join(f", ${name}: String!" for name in variables)
    return (
        f"query($owner: String!, $name: String!{given}) {{\n"
        "  repository(owner: $owner, name: $name) {\n"
        f"    {' '.join(files)}\n"
        f"    defaultBranchRef {{ target {{ ... on Commit {{ oid {' '.join(past)} }} }} }}\n"
        "  }\n}",
        variables,
    )


def _looked_at(place: Place) -> tuple[str, ...]:
    return tuple(folder for folder in place.folders if folder)


def read(found: tuple[Place, ...], answer: dict[str, Any]) -> tuple[Part, ...]:
    """`answer` is what GitHub says to `question`."""
    branch = (answer["defaultBranchRef"] or {}).get("target") or {}
    return tuple(_part(at, place, answer, branch) for at, place in enumerate(found))


def _part(at: int, place: Place, answer: dict[str, Any], branch: dict[str, Any]) -> Part:
    text = (answer.get(f"m{at}") or {}).get("text") or ""
    latest = [
        node
        for number in range(len(_looked_at(place)))
        for node in branch[f"p{at}_{number}"]["nodes"]
        # Raising the version says nothing of what changed.
        if not node["message"].startswith("chore(main): release")
    ]
    last = max(latest, key=lambda node: node["committedDate"], default=None)
    kind = place.kind
    if kind == "ios" and "macOS" in text and not re.search(r"\biOS\b", text):
        kind = "mac"
    return Part(
        kind=kind,
        folders=place.folders if place.folders != ("",) else (),
        tech=_tech(place, text),
        changed=Changed(title=last["message"].partition("\n")[0], at=last["committedDate"])
        if last
        else None,
    )


def _tech(place: Place, text: str) -> str:
    try:
        if place.manifest.endswith("package.json"):
            told = json.loads(text)
            needs = told.get("dependencies", {}) | told.get("devDependencies", {})
            return _named(_PAGES, needs) or place.tech or "HTML"
        if place.manifest.endswith("pyproject.toml"):
            told = tomllib.loads(text)
            lines = told.get("project", {}).get("dependencies", [])
            needs = {re.split(r"[^\w.-]", line, maxsplit=1)[0].casefold(): "" for line in lines}
            return _named(_SERVERS, needs) or place.tech
    except ValueError, AttributeError, TypeError:
        # Somebody's broken file is no reason to say nothing of the rest.
        pass
    return place.tech


def _named(known: tuple[tuple[str, str], ...], needs: dict[str, str]) -> str:
    for package, name in known:
        if package in needs:
            version = re.match(r"[\^~>=v\s]*(\d+)", needs[package])
            return f"{name} {version[1]}" if version else name
    return ""


def with_holes(parts: tuple[Part, ...], holes: Iterable[tuple[str, str]]) -> tuple[Part, ...]:
    """Each with the packages that have a hole there. `holes` are manifests and packages."""
    found: dict[int, set[str]] = {}
    for manifest, package in holes:
        owners = [
            (len(folder), at)
            for at, part in enumerate(parts)
            for folder in part.folders or ("",)
            if (under(manifest, (folder,)) if folder else "/" not in manifest)
        ]
        if owners:
            found.setdefault(max(owners, key=lambda each: each[0])[1], set()).add(package)
    return tuple(
        part.model_copy(update={"holes": len(found.get(at, ()))}) for at, part in enumerate(parts)
    )
