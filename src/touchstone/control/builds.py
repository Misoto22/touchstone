"""The apps in the owner's folders that run in a simulator, and building them."""

import hashlib
import json
import os
import plistlib
import re
from collections.abc import Iterator
from pathlib import Path
from typing import Any

from touchstone.command import environment, run
from touchstone.config import ConfigError
from touchstone.control.jobs import Job, Jobs
from touchstone.control.simulators import Simulators
from touchstone.kept import Kept
from touchstone.machine import states_directory
from touchstone.records import Record

#: Folders below a code folder that are looked into.
_DEPTH = 5
_SKIPPED = {
    *("node_modules", "Pods", "DerivedData", "build", "dist", "target", "vendor", "Carthage"),
    *("SourcePackages", "checkouts", "public"),
}
#: Seconds what was found counts.
_FRESH = 600
_HANDS = Path(__file__).with_name("hands")
_STEP = re.compile(
    r"^(?:SwiftCompile|CompileC|SwiftDriver|CompileAssetCatalog|CompileXCStrings|Ld|CodeSign"
    r"|ProcessInfoPlistFile|CopySwiftLibs|PhaseScriptExecution|SwiftEmitModule) "
)
_PLATFORMS = {"iOS": "iphonesimulator", "tvOS": "appletvsimulator"}


class App(Record):
    """One app of one checkout."""

    id: str
    name: str
    #: The folder of its project below the code folder it was found in.
    place: str
    branch: str
    platforms: tuple[str, ...]


class Builds:
    def __init__(self, code: tuple[Path, ...], simulators: Simulators, jobs: Jobs) -> None:
        self._code = code
        self._simulators = simulators
        self._jobs = jobs
        self._found: dict[str, tuple[App, Path]] = {}
        #: To look through all folders takes seconds, so the phone is told what was found last.
        self._looked = Kept(lambda _: bool(self.apps(again=True)), fresh=_FRESH, at_once=1)

    def remember(self) -> Any:
        return [[app.model_dump(mode="json"), str(root)] for app, root in self._found.values()]

    def restore(self, told: Any) -> None:
        found = [(App.model_validate(app), Path(root)) for app, root in told]
        self._found = {app.id: (app, root) for app, root in found if root.exists()}

    def known(self) -> tuple[App, ...]:
        """What was found last. It is looked for again meanwhile, if that was long ago."""
        self._looked.of("")
        return tuple(app for app, _ in self._found.values())

    def apps(self, *, again: bool = False) -> tuple[App, ...]:
        if again or not self._found:
            self._found = {app.id: (app, root) for app, root in self._search()}
        return tuple(app for app, _ in self._found.values())

    def build(self, id_: str, udid: str) -> Job:
        """Build it as it lies there, install it and open it."""
        self.apps()
        if id_ not in self._found:
            raise ConfigError("there is no such app")
        app, root = self._found[id_]
        simulator = self._simulators.find(udid)
        if simulator.platform not in app.platforms:
            raise ConfigError(f"this app does not run on {simulator.platform}")
        job = Job("build", app.name, udid)

        def work(job: Job) -> bool:
            return self._make(job, app, root, udid, simulator.platform)

        if self._jobs.begin(job, work) is None:
            raise ConfigError("something is being done with this simulator already")
        return job

    def _make(self, job: Job, app: App, root: Path, udid: str, platform: str) -> bool:
        env = environment("DEVELOPER_DIR")
        place = states_directory() / "builds" / app.id
        place.mkdir(parents=True, exist_ok=True)
        if (root / "project.yml").exists():
            job.detail = "generating the project"
            if not job.run(["xcodegen", "generate"], cwd=root, env=env):
                return False
        project = _project(root)
        if project is None:
            job.detail = "there is no Xcode project"
            return False
        if not self._simulators.find(udid).is_on and not self._simulators.start(job, udid):
            return False
        kept = place / "steps.json"
        usual = json.loads(kept.read_text()) if kept.exists() else {}
        steps = 0

        def line(text: str) -> None:
            nonlocal steps
            if ": error: " in text or text.startswith("error: "):
                job.detail = text.rpartition("error: ")[2][:200]
            elif job.detail.endswith(":") and text.strip():
                # The reason stands on the line after.
                job.detail = text.strip()[:200]
            elif _STEP.match(text):
                steps += 1
                if usual.get(platform):
                    job.share = round(min(0.95, steps / usual[platform]), 3)
                job.detail = text.split(" ", 1)[0]

        job.detail, job.share = "compiling", 0.0 if usual.get(platform) else None
        command = [
            *("xcodebuild", "build", "-scheme", app.name, *project),
            *("-destination", f"id={udid}", "-configuration", "Debug"),
            *("-derivedDataPath", str(place / "data"), "-skipMacroValidation"),
        ]
        if not job.run(command, cwd=root, env=env, line=line):
            return False
        kept.write_text(json.dumps(usual | {platform: max(steps, 1)}))
        job.share, job.detail = 0.97, "installing"
        built = _product(place / f"data/Build/Products/Debug-{_PLATFORMS[platform]}", app.name)
        if built is None:
            job.detail = "the scheme built no app"
            return False
        path, bundle = built
        for command in (("install", udid, str(path)), ("launch", udid, bundle)):
            if not job.run(["xcrun", "simctl", *command], env=env):
                return False
        job.share, job.detail = 1.0, ""
        return True

    def _search(self) -> Iterator[tuple[App, Path]]:
        for code in self._code:
            for root in _projects(code, _DEPTH):
                place = str(root.relative_to(code))
                branch = run(["git", "branch", "--show-current"], cwd=root, timeout=10)
                for name, platforms in _schemes(root):
                    digest = hashlib.sha256(f"{root}\0{name}".encode()).hexdigest()[:12]
                    yield (
                        App(
                            id=digest,
                            name=name,
                            place=place,
                            branch=branch.stdout.strip(),
                            platforms=platforms,
                        ),
                        root,
                    )


def _projects(folder: Path, depth: int) -> Iterator[Path]:
    """Folders with a project, not below another one."""
    try:
        with os.scandir(folder) as found:
            inside = [Path(each.path) for each in found if each.is_dir(follow_symlinks=False)]
    except OSError:
        return
    if (folder / "project.yml").exists() or any(each.suffix == ".xcodeproj" for each in inside):
        yield folder
        return
    if depth:
        for each in sorted(inside):
            # What looks at simulators is a project too, and nobody wants to open it.
            if each != _HANDS and each.name not in _SKIPPED and not each.name.startswith("."):
                yield from _projects(each, depth - 1)


def _project(root: Path) -> tuple[str, str] | None:
    for suffix, option in ((".xcworkspace", "-workspace"), (".xcodeproj", "-project")):
        for each in sorted(root.glob(f"*{suffix}")):
            return option, each.name
    return None


def _schemes(root: Path) -> Iterator[tuple[str, tuple[str, ...]]]:
    """The names of the apps in a project, and the systems each runs on."""
    if (root / "project.yml").exists():
        yield from _generated((root / "project.yml").read_text(encoding="utf-8", errors="replace"))
        return
    for project in root.glob("*.xcodeproj"):
        text = (project / "project.pbxproj").read_text(encoding="utf-8", errors="replace")
        systems = _systems(text)
        # A scheme that Xcode makes by itself has the name of its target.
        targets = re.findall(
            r"isa = PBXNativeTarget;.*?\n\t\t\tname = \"?([^\";]+)\"?;.*?"
            r"productType = \"com\.apple\.product-type\.application\"",
            text,
            re.DOTALL,
        )
        for name in targets:
            if systems:
                yield name, systems


def _generated(text: str) -> Iterator[tuple[str, tuple[str, ...]]]:
    """From a file for XcodeGen. Only its targets matter, and they are always written alike."""
    targets = re.search(r"^targets:\n((?:[ \t].*\n|#.*\n|\n)*)", text + "\n", re.MULTILINE)
    if not targets:
        return
    for name, body in re.findall(
        r"^  ([\w .-]+|\"[^\"]+\"):[ \t]*\n((?:    .*\n|[ \t]*#.*\n|\n)*)", targets[1], re.MULTILINE
    ):
        if re.search(r"^    type: application *(?:#.*)?$", body, re.MULTILINE):
            systems = tuple(
                each
                for each in _PLATFORMS
                if re.search(
                    rf"^    (?:platform|supportedDestinations):(?:.|\n      *-)*\b{each}\b",
                    body,
                    re.MULTILINE,
                )
            )
            if systems:
                yield name.strip('"'), systems


def _systems(text: str) -> tuple[str, ...]:
    marks = {"iOS": "iphoneos", "tvOS": "appletvos"}
    return tuple(name for name, mark in marks.items() if mark in text)


def _product(folder: Path, name: str) -> tuple[Path, str] | None:
    """The app a scheme built, rather than one that came along for its tests."""
    found = []
    for path in folder.glob("*.app"):
        try:
            about = plistlib.loads((path / "Info.plist").read_bytes())
        except OSError, plistlib.InvalidFileException:
            continue
        if not path.stem.endswith("-Runner"):
            found.append((path.stem != name, -path.stat().st_mtime, path, about))
    if not found:
        return None
    _, _, path, about = min(found, key=lambda each: each[:2])
    return path, about["CFBundleIdentifier"]
