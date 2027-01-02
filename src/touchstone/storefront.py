"""Where each app stands with Apple: in the App Store, in review, and in TestFlight.

`asc` asks App Store Connect and keeps its key in the keychain, so no key is seen here. It is only
ever told to list. The states are Apple's own words.
"""

import json
import shutil
from collections.abc import Iterable, Mapping
from pathlib import Path
from typing import Any, Literal

from touchstone.command import environment, run
from touchstone.kept import Kept
from touchstone.lately import Lately
from touchstone.records import Record

Access = Literal["ready", "off", "asking", "absent", "signed_out"]
#: Seconds that what Apple said counts. It allows 3600 questions an hour, and an app takes four.
_FRESH, _PATIENCE = 600, 60
_BUILDS, _VERSIONS = 12, 10
#: A version in one of these is, or was, in the store.
_LIVE = ("READY_FOR_DISTRIBUTION", "READY_FOR_SALE")
_GONE = ("REPLACED_WITH_NEW_VERSION", "REMOVED_FROM_SALE", "DEVELOPER_REMOVED_FROM_SALE")


class Version(Record):
    version: str
    platform: str
    state: str
    created: str | None = None
    #: How it gets out once it is approved: `MANUAL`, `AFTER_APPROVAL` or `SCHEDULED`.
    release: str = ""
    #: When it was last sent to App Review.
    submitted: str | None = None


class Build(Record):
    number: str
    version: str = ""
    platform: str = ""
    uploaded: str | None = None
    expires: str | None = None
    is_expired: bool = False
    #: `PROCESSING`, `VALID`, `FAILED` or `INVALID`.
    processing: str = ""
    #: What testers of the team and those outside of it can do with it.
    internal: str = ""
    external: str = ""
    #: What Beta App Review says: `WAITING_FOR_REVIEW`, `IN_REVIEW`, `APPROVED` or `REJECTED`.
    review: str = ""
    submitted: str | None = None


class Group(Record):
    name: str
    is_internal: bool
    #: An address with which anybody can join.
    link: str = ""


class Shipped(Record):
    """One app, with what of it is where."""

    live: tuple[Version, ...] = ()
    #: What is being prepared, in review, or waits to be released.
    coming: tuple[Version, ...] = ()
    builds: tuple[Build, ...] = ()
    groups: tuple[Group, ...] = ()


class App(Record):
    id: str
    name: str
    bundle: str


class Storefront:
    def __init__(self, *, is_on: bool) -> None:
        self._is_on = is_on
        self._access = Kept(lambda _: access(), fresh=60, at_once=1, kind=Access)
        self._apps = Kept(lambda _: apps(), fresh=_FRESH, at_once=1, kind=tuple[App, ...])
        self._shipped = Kept(shipped, fresh=_FRESH, kind=Shipped)

    def keep_in(self, lately: Lately) -> None:
        lately.add("store-access", self._access)
        lately.add("store-apps", self._apps)
        lately.add("store-shipped", self._shipped)

    def told(self, project_of: Mapping[str, str], names: Iterable[str]) -> dict[str, Any]:
        """`project_of` a bundle identifier where the owner said it, and the `names` there are."""
        if not self._is_on:
            return {"access": "off", "apps": [], "problem": ""}
        may = self._access.of("").value or "asking"
        if may != "ready":
            return {"access": may, "apps": [], "problem": ""}
        known, found = {name.casefold(): name for name in names}, []
        all_ = self._apps.of("")
        for app in all_.value or ():
            project = project_of.get(app.bundle) or known.get(app.name.casefold(), "")
            if project == "-":
                continue
            heard = self._shipped.of(app.id)
            about = (heard.value or Shipped()).model_dump(mode="json")
            found.append(
                app.model_dump()
                | about
                | {"project": project, "asked": heard.asked}
                | {"problem": heard.problem}
            )
        return {"access": may, "apps": found, "problem": all_.problem}


def access() -> Access:
    if shutil.which("asc") is None:
        return "absent"
    result = run(["asc", "auth", "status"], cwd=Path.home(), timeout=20, env=_environment())
    try:
        told = json.loads(result.stdout)
    except json.JSONDecodeError:
        return "signed_out"
    has_own = told.get("environmentCredentialsComplete")
    return "ready" if told.get("credentials") or has_own else "signed_out"


def apps() -> tuple[App, ...]:
    told = _ask("apps", "list", "--paginate")
    found = (
        App(id=each["id"], name=each["attributes"]["name"], bundle=each["attributes"]["bundleId"])
        for each in told["data"]
    )
    return tuple(sorted(found, key=lambda app: app.name.casefold()))


def shipped(app: str) -> Shipped:
    versions = _ask("versions", "list", "--app", app, "--limit", str(_VERSIONS))
    reviews = _ask(
        *("review", "submissions-list", "--app", app, "--limit", "10"),
        *("--include", "appStoreVersionForReview"),
    )
    wanted = "preReleaseVersion,buildBetaDetail,betaAppReviewSubmission"
    builds = _ask(
        *("builds", "list", "--app", app, "--include", wanted),
        *("--sort", "-uploadedDate", "--limit", str(_BUILDS)),
    )
    groups = _ask("testflight", "groups", "list", "--app", app)
    live, coming = _versions(versions, _sent(reviews))
    return Shipped(
        live=live,
        coming=coming,
        builds=tuple(_build(each, _included(builds)) for each in builds["data"]),
        groups=tuple(_group(each["attributes"]) for each in groups["data"]),
    )


def _environment() -> dict[str, str]:
    # It refuses by itself whatever would change something, and tells nobody what it was asked.
    return environment() | {"ASC_READ_ONLY": "1", "DO_NOT_TRACK": "1"}


def _ask(*words: str) -> dict[str, Any]:
    argv = ["asc", *words, "--output", "json"]
    result = run(argv, cwd=Path.home(), timeout=_PATIENCE, env=_environment())
    if not result.ok:
        raise RuntimeError(result.tail(200) or f"asc ended with {result.code}")
    return json.loads(result.stdout)


def _versions(
    told: Mapping[str, Any], sent: Mapping[str, str]
) -> tuple[tuple[Version, ...], tuple[Version, ...]]:
    live: dict[str, Version] = {}
    coming: dict[str, Version] = {}
    newest = sorted(told["data"], key=lambda each: each["attributes"]["createdDate"], reverse=True)
    for each in newest:
        about = each["attributes"]
        # The older attribute still calls replaced versions ready, so it only counts alone.
        state = about.get("appVersionState") or about.get("appStoreState") or ""
        if state in _GONE:
            continue
        where = live if state in _LIVE else coming
        where.setdefault(
            about["platform"],
            Version(
                version=about["versionString"],
                platform=about["platform"],
                state=state,
                created=about.get("createdDate"),
                release=about.get("releaseType") or "",
                submitted=sent.get(each["id"]),
            ),
        )
    return tuple(live.values()), tuple(coming.values())


def _sent(told: Mapping[str, Any]) -> dict[str, str]:
    """When each version was last sent to review, by its id."""
    found: dict[str, str] = {}
    for each in told["data"]:
        version, date = _related(each, "appStoreVersionForReview"), each["attributes"]
        if version and (sent := date.get("submittedDate")):
            found[version] = max(sent, found.get(version, ""))
    return found


def _related(each: Mapping[str, Any], name: str) -> str:
    data = ((each.get("relationships") or {}).get(name) or {}).get("data") or {}
    return data.get("id", "")


def _included(told: Mapping[str, Any]) -> dict[tuple[str, str], dict[str, Any]]:
    return {
        (each["type"], each["id"]): each.get("attributes") or {}
        for each in told.get("included") or ()
    }


def _build(each: Mapping[str, Any], beside: Mapping[tuple[str, str], dict[str, Any]]) -> Build:
    about = each["attributes"]
    version = beside.get(("preReleaseVersions", _related(each, "preReleaseVersion")), {})
    beta = beside.get(("buildBetaDetails", _related(each, "buildBetaDetail")), {})
    review = beside.get(("betaAppReviewSubmissions", _related(each, "betaAppReviewSubmission")), {})
    return Build(
        number=about["version"],
        version=version.get("version") or "",
        platform=version.get("platform") or "",
        uploaded=about.get("uploadedDate"),
        expires=about.get("expirationDate"),
        is_expired=bool(about.get("expired")),
        processing=about.get("processingState") or "",
        internal=beta.get("internalBuildState") or "",
        external=beta.get("externalBuildState") or "",
        review=review.get("betaReviewState") or "",
        submitted=review.get("submittedDate"),
    )


def _group(about: Mapping[str, Any]) -> Group:
    link = about.get("publicLink") if about.get("publicLinkEnabled") else ""
    return Group(name=about["name"], is_internal=bool(about["isInternalGroup"]), link=link or "")
