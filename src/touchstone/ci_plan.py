"""What a run of a workflow is going to do, as its file says it.

GitHub names a job only once it can begin. The file knows all of them before, what each waits for,
and which belong together. It is read at the commit of the run, with the workflows that it calls.
"""

import itertools
import re
from collections.abc import Callable, Iterator, Mapping
from typing import Any, TypeIs

import yaml

from touchstone.ci_jobs import Job, Stage
from touchstone.records import Record

#: Workflows that call others may do so this deep, and a matrix makes at most so many.
_DEEP, _LEGS = 8, 256
#: Bytes of a file that is still read.
_LARGEST = 400_000
_EXPRESSION = re.compile(r"\$\{\{\s*(.*?)\s*\}\}", re.DOTALL)
_MATRIX = re.compile(r"matrix\.([\w-]+)")
#: How GitHub writes a job of a workflow that was called.
_JOINT = " / "

#: The text of a workflow file by its address in the run, or nothing where it cannot be read.
Files = Callable[[str], str]
#: What YAML calls a mapping. Its keys may be anything, and mostly are text.
Map = dict[str, Any]


class Planned(Record):
    """A stage, and how the jobs are called that belong to it."""

    stage: Stage
    pattern: str


def read(path: str, files: Files) -> tuple[Planned, ...]:
    """The stages of the workflow at `path`, in the order of its file."""
    return tuple(_stages(path, files, "", "", "", (), _DEEP))


def put_together(
    plan: tuple[Planned, ...], jobs: tuple[Job, ...], usual: Mapping[str, float]
) -> tuple[Stage, ...]:
    """The stages with the jobs of the run. What no stage knows stands for itself, at the end.

    `usual` has the seconds that jobs took before, by their names.
    """
    if not plan:
        return ()
    known = [(re.compile(each.pattern), each) for each in plan]
    of: dict[str, list[Job]] = {}
    strays = []
    for job in jobs:
        fits = [each for pattern, each in known if pattern.fullmatch(job.name)]
        if fits:
            # Of several, the one that says the most of the name by itself.
            best = max(fits, key=lambda each: len(each.pattern.replace(".+?", "")))
            of.setdefault(best.stage.key, []).append(job)
        else:
            strays.append(Stage(key=f"#{job.id}", name=job.name, jobs=(job.id,)))
    found = []
    for each in plan:
        own = of.get(each.stage.key, [])
        there = {job.name for job in own}
        # Once a matrix has begun, GitHub names all of it.
        legs = () if own else tuple(leg for leg in each.stage.legs if leg not in there)
        pattern = re.compile(each.pattern)
        taken = [usual[name] for name in there if name in usual] or [
            seconds for name, seconds in usual.items() if pattern.fullmatch(name)
        ]
        more = {"jobs": tuple(job.id for job in own), "legs": legs}
        found.append(each.stage.model_copy(update=more | {"usual": max(taken, default=None)}))
    return (*found, *strays)


def _stages(
    path: str,
    files: Files,
    key: str,
    name: str,
    pattern: str,
    needs: tuple[str, ...],
    deep: int,
) -> Iterator[Planned]:
    """Those of one file. `key`, `name` and `pattern` are of whoever called it, `needs` what that
    waits for."""
    jobs = _jobs(files(path))
    inner: dict[str, tuple[Planned, ...]] = {}
    for each, told in _in_order(jobs):
        wanted = tuple(word for word in _words(told.get("needs")) if word in inner)
        # Who waits for a workflow that was called waits for what is last in it.
        before = tuple(dict.fromkeys(last for word in wanted for last in _last(inner[word])))
        own = told.get("name")
        shown = own if isinstance(own, str) and own.strip() else each
        strategy = told.get("strategy")
        matrix = strategy.get("matrix") if is_map(strategy) else None
        stage_key = f"{key}{each}"
        stage_name = f"{name}{_plain(shown, each)}"
        fits = pattern + _pattern(shown, has_matrix=matrix is not None)
        called = told.get("uses")
        made: tuple[Planned, ...] = ()
        if isinstance(called, str) and deep:
            further = _address(called, path)
            made = tuple(
                _stages(
                    further,
                    files,
                    f"{stage_key}{_JOINT}",
                    f"{stage_name}{_JOINT}",
                    f"{fits}{re.escape(_JOINT)}",
                    before or needs,
                    deep - 1,
                )
            )
        if not made:
            legs = tuple(f"{name}{leg}" for leg in _legs(shown, matrix)) if matrix else ()
            if called:
                # A workflow that cannot be read: whatever it does belongs to this one.
                fits = f"{fits}(?:{re.escape(_JOINT)}.+?)?"
            stage = Stage(
                key=stage_key,
                name=stage_name,
                needs=before or needs,
                legs=legs,
                environment=_environment(told.get("environment")),
            )
            made = (Planned(stage=stage, pattern=fits),)
        inner[each] = made
    by_file = list(jobs)
    for each in sorted(inner, key=by_file.index):
        yield from inner[each]


def load(text: str) -> Map:
    """A file as far as it can be read, and otherwise nothing."""
    if not text or len(text) > _LARGEST:
        return {}
    try:
        told = yaml.safe_load(text)
    except yaml.YAMLError, RecursionError, ValueError:
        return {}
    return told if is_map(told) else {}


def _jobs(text: str) -> Map:
    jobs = load(text).get("jobs")
    return {str(key): job for key, job in jobs.items() if is_map(job)} if is_map(jobs) else {}


def _in_order(jobs: Mapping[str, dict[str, Any]]) -> Iterator[tuple[str, dict[str, Any]]]:
    """Each after those it waits for. What waits for itself is left out, as GitHub refuses it."""
    left, done = dict(jobs), set[str]()
    while left:
        ready = [
            key
            for key, job in left.items()
            if all(word in done or word not in jobs for word in _words(job.get("needs")))
        ]
        if not ready:
            return
        for key in ready:
            yield key, left.pop(key)
            done.add(key)


def _last(stages: tuple[Planned, ...]) -> tuple[str, ...]:
    waited_for = {need for each in stages for need in each.stage.needs}
    return tuple(each.stage.key for each in stages if each.stage.key not in waited_for)


def _address(called: str, path: str) -> str:
    """Where a workflow that is called lies: beside this one, or in another repository."""
    if not called.startswith("./"):
        return called
    repository, _, version = split(path)
    place = called.removeprefix("./")
    return f"{repository}/{place}@{version}" if repository else place


def split(path: str) -> tuple[str, str, str]:
    """`owner/name`, the file and its version, the first and last empty for the run's own."""
    if path.startswith("."):
        return "", path, ""
    place, _, version = path.partition("@")
    owner, _, rest = place.partition("/")
    name, _, file = rest.partition("/")
    return f"{owner}/{name}", file, version


def _pattern(name: str, *, has_matrix: bool) -> str:
    """What the jobs of it are called at GitHub, which fills in what the file leaves open."""
    parts = _EXPRESSION.split(name)
    # Every second part is an expression.
    made = "".join(".+?" if at % 2 else re.escape(part) for at, part in enumerate(parts))
    # Where its name does not say which one of a matrix it is, GitHub puts that behind it.
    is_named = any(_MATRIX.search(part) for part in parts[1::2])
    return made + (r"(?: \(.+?\))?" if has_matrix and not is_named else "")


def _plain(name: str, key: str) -> str:
    """Its name without what only a run fills in."""
    bare = re.sub(r"\(\s*[,/|·-]*\s*\)|\[\s*\]", "", _EXPRESSION.sub("", name))
    bare = re.sub(r"\s{2,}", " ", bare).strip(" -\u2013\u2014:,/|·")
    return bare or key


def _legs(name: str, matrix: Any) -> Iterator[str]:
    """What the jobs of a matrix will be called, where the file alone says it."""
    for leg in itertools.islice(_combined(matrix), _LEGS):
        if any(_MATRIX.search(part) for part in _EXPRESSION.findall(name)):
            filled = _EXPRESSION.sub(lambda found, leg=leg: _value(found[1], leg), name)
            if "${{" in filled:
                return
            yield filled
        else:
            yield f"{name} ({', '.join(_said(value) for value in leg.values())})"


def _combined(matrix: Any) -> Iterator[dict[str, Any]]:
    if not is_map(matrix):
        return
    axes = {key: value for key, value in matrix.items() if key not in ("include", "exclude")}
    if any(not isinstance(values, list) for values in axes.values()):
        return
    more = matrix.get("include") or []
    less = matrix.get("exclude") or []
    if not isinstance(more, list) or not isinstance(less, list):
        return
    made = []
    for values in itertools.islice(itertools.product(*axes.values()), _LEGS) if axes else ():
        leg = dict(zip(axes, values, strict=True))
        if not any(is_map(out) and out.items() <= leg.items() for out in less):
            made.append(leg)
    own = [dict(leg) for leg in made]
    for extra in filter(is_map, more):
        shared = {key: value for key, value in extra.items() if key in axes}
        fits = [at for at, leg in enumerate(own) if shared.items() <= leg.items()]
        if axes and fits:
            for at in fits:
                made[at] = made[at] | extra
        else:
            made.append(dict(extra))
    yield from made


def _value(expression: str, leg: Mapping[str, Any]) -> str:
    found = _MATRIX.fullmatch(expression)
    return _said(leg[found[1]]) if found and found[1] in leg else f"${{{{{expression}}}}}"


def _said(value: Any) -> str:
    return str(value).lower() if isinstance(value, bool) else str(value)


def _environment(told: Any) -> str:
    name = told.get("name") if is_map(told) else told
    return name if isinstance(name, str) and "${{" not in name else ""


def _words(told: Any) -> tuple[str, ...]:
    if isinstance(told, str):
        return (told,)
    return tuple(each for each in told if isinstance(each, str)) if isinstance(told, list) else ()


def is_map(told: Any) -> TypeIs[Map]:
    return isinstance(told, dict)
