"""Pictures and films made on one of the owner's machines, by the ComfyUI there.

It has a queue and a past of its own, in which the work of other programs is too, and all of that is
told. What is asked for from here goes into the same queue.
"""

import datetime as dt
import json
import random
import re
import threading
import time
import urllib.error
import urllib.request
import uuid
from collections.abc import Callable
from concurrent.futures import ThreadPoolExecutor
from typing import Any, Literal
from urllib.parse import quote, urlencode

from touchstone.config import ConfigError
from touchstone.studios import sizes
from touchstone.studios.kinds import SIZES, File, Memory, Model, Studio, Use, Wish, Work, now
from touchstone.studios.listening import Listener
from touchstone.studios.shelf import Shelf
from touchstone.studios.templates import (
    LOADERS,
    Graph,
    Missing,
    Template,
    seed_of,
    seeded,
    size_for,
    templates,
)

#: Seconds that an answer counts: of the queue, of the same while it says what changes, and of which
#: models there are.
_FRESH, _FRESH_HEARD, _FRESH_MODELS = 2.0, 30.0, 600.0
_PATIENCE = 8
#: Jobs of the past that are asked for the first time and later, and that are told with the queue.
_FIRST, _LATER, _PAST = 500, 30, 12
#: Bytes of one file at most.
_LARGEST = 400_000_000
#: The folders of ComfyUI that hold whole models. What only alters one is not named.
_FOLDERS = ("diffusion_models", "unet_gguf", "checkpoints")
_FILM = re.compile(r"i2v|t2v|video|wan2|ltx|mochi|animate", re.IGNORECASE)
#: How a file says in what form its numbers are. Nobody asks for a model by that.
_FORM = re.compile(
    r"[-_.](?:int8|int4|q\d(?:_\w+)*|fp\d+|bf\d+|convrot|comfy|scaled|gguf|(?:high|low)_?noise)"
    r"(?=[-_.]|$)",
    re.IGNORECASE,
)
_SOME = 2**28
_NO_WORKFLOW = "no workflow is known for it"


class Comfy:
    def __init__(self, id_: str, name: str, address: Callable[[], str], shelf: Shelf) -> None:
        """`address` is where it answers now. It may take a moment, and raise `OSError`."""
        self.id, self._address, self._shelf = id_, address, shelf
        self._known = Studio(id=id_, provider="local", name=name, problem="it was not asked yet")
        self._files: dict[str, list[dict[str, str]]] = {}
        self._graphs: dict[str, tuple[Graph, dict[str, Any]]] = {}
        #: How far each is, and how it looks by now.
        self._progress: dict[str, float] = {}
        self._looks: dict[str, tuple[int, File]] = {}
        self._asked, self._is_read = float("-inf"), False
        self._models: tuple[float, tuple[Model, ...]] = float("-inf"), ()
        self._fitted: dict[str, list[Template]] = {}
        self._choices: dict[str, dict[str, Any]] = {}
        self._lock = threading.Lock()
        self._pool = ThreadPoolExecutor(max_workers=1, thread_name_prefix="comfy")
        self._client = uuid.uuid4().hex
        self._listener = Listener(
            address, self._client, changed=self._stale, moved=self._move, looks=self._see
        )

    def remember(self) -> Any:
        """What it drew lately is asked for again with the files that belong to it."""
        return self._known.model_dump(mode="json", exclude={"works"})

    def restore(self, told: Any) -> None:
        self._known = Studio.model_validate(told | {"name": self._known.name, "id": self.id})

    def told(self) -> Studio:
        self._ask_if_old()
        if not self._known.problem:
            self._listener.wake()
        known = self._known
        return known.model_copy(update={"works": tuple(self._now(each) for each in known.works)})

    def _now(self, work: Work) -> Work:
        """With how far it is this moment."""
        if work.state != "running":
            return work
        look = self._looks.get(work.id)
        return work.model_copy(
            update={"progress": self._progress.get(work.id), "look": look[0] if look else 0}
        )

    # What is asked of it.

    def draw(self, wish: Wish, start: File | None) -> tuple[str, ...]:
        template = self._template(wish.model, edits=start is not None)
        size = size_for(wish.shape, sizes.size(start[0]) if start else None)
        picture = self._upload(start) if start else ""
        by = {"project": wish.project, "session": ""}
        made = []
        for number in range(wish.number):
            seed = random.getrandbits(48) if wish.seed is None else wish.seed + number
            graph = template.filled(wish.words, seed, size or SIZES["1:1"], picture)
            made.append(self._send(graph, {"touchstone": by}))
        self._stale()
        return tuple(made)

    def stop(self, work: str) -> None:
        """One that waits is taken out, and the one that runs ends where it is. No other one."""
        queue = self._read("/queue")
        if any(each[1] == work for each in queue["queue_running"]):
            self._post("/interrupt", {"prompt_id": work})
        elif any(each[1] == work for each in queue["queue_pending"]):
            self._post("/queue", {"delete": [work]})
        else:
            raise ConfigError("it is not waiting or running any more")
        self._stale()

    def again(self, work: str, *, same: bool) -> tuple[str, ...]:
        """The same once more, as it was made then."""
        graph, extra = self._graph(work)
        if not same:
            graph = seeded(graph, random.getrandbits(48))
        made = self._send(graph, {"touchstone": _by(extra) or {"project": "", "session": ""}})
        self._stale()
        return (made,)

    def front(self, work: str) -> None:
        """Before all others that wait. ComfyUI cannot move one, so it is taken out and put in
        again under its own name."""
        queue = self._read("/queue")
        waiting = queue["queue_pending"]
        mine = next((each for each in waiting if each[1] == work), None)
        if mine is None:
            raise ConfigError("it is not waiting any more")
        first = min(each[0] for each in waiting)
        if mine[0] == first:
            return
        self._post("/queue", {"delete": [work]})
        if any(each[1] == work for each in self._read("/queue")["queue_running"]):
            # Its turn came in this moment.
            return
        body = {"prompt": mine[2], "prompt_id": work, "number": first - 1, "extra_data": mine[3]}
        self._post("/prompt", body | {"client_id": mine[3].get("client_id") or self._client})
        self._stale()

    def look(self, work: str) -> File:
        found = self._looks.get(work)
        if found is None:
            raise ConfigError("there is no picture of it yet")
        return found[1]

    def file(self, work: str, number: int) -> File:
        """One as it was made. What ComfyUI has forgotten is there only small."""
        files = self._files.get(work)
        if files is None:
            kept = self._shelf.find(self.id, work)
            files = kept[1].get("files", []) if kept else []
        if not 0 <= number < len(files):
            raise ConfigError("there is no such picture")
        try:
            return self._get("/view?" + urlencode(files[number]))
        except OSError as error:
            if self._shelf.has_small(self.id, work, number):
                return self._shelf.small(self.id, work, number)
            raise ConfigError("the machine no longer has this picture") from error

    def small(self, work: str, number: int) -> File:
        return self._shelf.small(self.id, work, number, lambda: self.file(work, number))

    # How it is asked.

    def _get(self, path: str) -> File:
        with urllib.request.urlopen(self._address() + path, timeout=_PATIENCE) as answer:
            return answer.read(_LARGEST), answer.headers.get_content_type()

    def _read(self, path: str) -> Any:
        try:
            return json.loads(self._get(path)[0])
        except OSError as error:
            raise ConfigError("ComfyUI does not answer") from error

    def _post(self, path: str, body: Any, kind: str = "application/json") -> Any:
        data = body if isinstance(body, bytes) else json.dumps(body).encode()
        try:
            asked = urllib.request.Request(
                self._address() + path, data=data, headers={"Content-Type": kind}
            )
            with urllib.request.urlopen(asked, timeout=_PATIENCE * 2) as answer:
                return json.loads(answer.read(_LARGEST) or b"{}")
        except urllib.error.HTTPError as error:
            raise ConfigError(f"ComfyUI refused it: {_why(error.read(100_000))}") from error
        except OSError as error:
            raise ConfigError("ComfyUI does not answer") from error
        except ValueError:
            return {}

    def _send(self, graph: Graph, extra: dict[str, Any]) -> str:
        # Pictures of how far it is are off unless a work asks for them.
        extra |= {"preview_method": "latent2rgb"}
        return self._post(
            "/prompt", {"prompt": graph, "client_id": self._client, "extra_data": extra}
        )["prompt_id"]

    def _upload(self, start: File) -> str:
        edge, kind = uuid.uuid4().hex, start[1].rpartition("/")[2]
        head = (
            f'--{edge}\r\nContent-Disposition: form-data; name="image"; '
            f'filename="touchstone-{edge[:12]}.{kind}"\r\nContent-Type: {start[1]}\r\n\r\n'
        )
        body = head.encode() + start[0] + f"\r\n--{edge}--\r\n".encode()
        told = self._post("/upload/image", body, f"multipart/form-data; boundary={edge}")
        folder = told.get("subfolder")
        return f"{folder}/{told['name']}" if folder else told["name"]

    def _stale(self) -> None:
        """Something changed there. Whoever waits for news hears it with the next look."""
        self._asked = min(self._asked, 0.0)

    def _move(self, work: str, share: float) -> None:
        if work := work or self._running():
            self._progress[work] = round(share, 3)

    def _see(self, work: str, picture: bytes, kind: str) -> None:
        if work := work or self._running():
            before = self._looks.get(work)
            self._looks[work] = (before[0] + 1 if before else 1), (picture, kind)

    def _running(self) -> str:
        return next((each.id for each in self._known.works if each.state == "running"), "")

    def _ask_if_old(self) -> None:
        with self._lock:
            fresh = _FRESH_HEARD if self._listener.hears else _FRESH
            if time.monotonic() - self._asked < fresh:
                return
            self._asked = float("inf")
        self._pool.submit(self._ask)

    def _ask(self) -> None:
        try:
            now_, past = (
                self._read("/queue"),
                self._read(f"/history?max_items={_LATER if self._is_read else _FIRST}"),
            )
            running = [_work(each, "running") for each in now_["queue_running"]]
            waiting = [
                _work(each, "waiting") for each in sorted(now_["queue_pending"], key=lambda e: e[0])
            ]
            done = [self._take_in(id_, each) for id_, each in reversed(past.items())]
            self._is_read = True
            self._forget({each.id for each in running})
            found = {
                "problem": "",
                "works": (*running, *waiting, *done[:_PAST]),
                "memory": self._memory(),
                "models": self._find_models(),
            }
        except OSError, ValueError, KeyError, TypeError, IndexError, ConfigError:
            found = {"problem": "ComfyUI does not answer"}
        finally:
            self._asked = time.monotonic()
        self._known = self._known.model_copy(update=found)

    def _take_in(self, id_: str, told: dict[str, Any]) -> Work:
        """One of the past, which is written down the first time it is seen."""
        files = _files(told["outputs"])
        work = _past(told, files)
        if id_ not in self._files:
            self._files[id_] = files
            graph, extra = told["prompt"][2], {"touchstone": _by(told["prompt"][3])}
            if self._shelf.find(self.id, id_) is None:
                self._shelf.put(self.id, (work, {"graph": graph, "extra": extra, "files": files}))
            if work.state == "done":
                for number in range(len(files)):
                    self._shelf.later(lambda number=number: self.small(id_, number))
        return work

    def _forget(self, running: set[str]) -> None:
        for known in (self._progress, self._looks):
            for id_ in known.keys() - running:
                known.pop(id_, None)

    def _memory(self) -> Memory | None:
        device = next(iter(self._read("/system_stats").get("devices") or ()), None)
        if not device:
            return None
        # A few bytes more or less are no news.
        free = round(device["vram_free"] / _SOME) * _SOME
        return Memory(total=device["vram_total"], free=free)

    def _graph(self, work: str) -> tuple[Graph, dict[str, Any]]:
        kept = self._shelf.find(self.id, work)
        if kept is None or not kept[1].get("graph"):
            raise ConfigError("nobody knows any more how it was made")
        return kept[1]["graph"], kept[1].get("extra", {})

    # Which models there are, and what can be made with them.

    def _find_models(self) -> tuple[Model, ...]:
        asked, known = self._models
        if time.monotonic() - asked < _FRESH_MODELS:
            return known
        self._choices.clear()
        names: dict[str, Model] = {}
        for folder in _FOLDERS:
            try:
                listed = json.loads(self._get(f"/models/{quote(folder)}")[0])
            except urllib.error.HTTPError:
                # An add-on that is not there has no folder either.
                continue
            for file in listed:
                name = title(file)
                names.setdefault(
                    name, Model(id=name, name=name, use=_use(file), problem=_NO_WORKFLOW)
                )
        fitted: dict[str, list[Template]] = {}
        missing: dict[str, str] = {}
        for each in templates():
            try:
                fit = each.fitted(self._offered)
            except Missing as error:
                missing.setdefault(each.name, str(error))
                continue
            fitted.setdefault(title(fit.model()) or each.name, []).append(fit)
        for name, fits in fitted.items():
            before = names.get(name) or Model(id=name, name=name, use=_use(name))
            names[name] = before.model_copy(
                update={
                    "problem": "",
                    "writes": any(not each.edits for each in fits),
                    "edits": any(each.edits for each in fits),
                    "shapes": tuple(SIZES),
                    "seeds": True,
                }
            )
        self._fitted = fitted
        found = tuple(
            sorted(
                names.values(), key=lambda each: (each.use, bool(each.problem), each.name.lower())
            )
        )
        self._models = time.monotonic(), found
        return found

    def _offered(self, kind: str, name: str) -> tuple[str, ...] | None:
        if kind not in self._choices:
            told = json.loads(self._get(f"/object_info/{quote(kind)}")[0])
            if kind not in told:
                raise Missing(f"the node {kind} is not there")
            inputs = told[kind]["input"]
            self._choices[kind] = {**inputs.get("required", {}), **inputs.get("optional", {})}
        given = self._choices[kind].get(name)
        if not given:
            return None
        if isinstance(given[0], list):
            return tuple(given[0])
        # As newer nodes say it.
        return tuple(given[1].get("options") or ()) if given[0] == "COMBO" else None

    def _template(self, model: str, *, edits: bool) -> Template:
        found = self._fitted.get(model)
        if not found:
            self._models = float("-inf"), self._models[1]
            try:
                self._find_models()
            except (OSError, ValueError) as error:
                raise ConfigError("ComfyUI does not answer") from error
            found = self._fitted.get(model, [])
        fits = next((each for each in found if each.edits == edits), None)
        if fits is None:
            what = "begin with a picture" if edits else "draw without a picture to begin with"
            raise ConfigError(
                f"{model} cannot {what} here" if found else f"{model}: {_NO_WORKFLOW}"
            )
        return fits


def title(file: str) -> str:
    """A model as people call it, from the name of its file."""
    plain = file.replace("\\", "/").rpartition("/")[2]
    name = plain.rpartition(".")[0] if re.search(r"\.[a-z]{2,11}$", plain) else plain
    while (shorter := _FORM.sub("", name)) != name:
        name = shorter
    return re.sub(r"[-_]+", " ", name).strip()


def _use(name: str) -> Use:
    return "video" if _FILM.search(name) else "image"


def _by(extra: Any) -> dict[str, str]:
    """Who asked. ComfyUI keeps what is sent as `extra_data`, and ours has its own part there:
    `{"touchstone": {"project": "...", "session": "..."}}`."""
    told = extra.get("touchstone") if isinstance(extra, dict) else None
    if not isinstance(told, dict):
        return {}
    return {name: str(told.get(name) or "")[:200] for name in ("project", "session")}


def _time(milliseconds: Any) -> str | None:
    if not isinstance(milliseconds, int | float):
        return None
    return dt.datetime.fromtimestamp(milliseconds / 1000, dt.UTC).isoformat(timespec="milliseconds")


def _work(told: list[Any], state: Literal["running", "waiting", "done", "failed"]) -> Work:
    _, id_, nodes, extra, *_ = told
    nodes = {name: each for name, each in nodes.items() if isinstance(each, dict)}
    inputs = [each.get("inputs", {}) for each in nodes.values()]
    models = [each[name] for each in inputs for name in LOADERS if isinstance(each.get(name), str)]
    words = [
        each[name]
        for each in inputs
        for name in ("prompt", "text")
        if isinstance(each.get(name), str) and each[name].strip()
    ]
    size = next(
        (
            (each["width"], each["height"])
            for each in inputs
            if all(isinstance(each.get(side), int) for side in ("width", "height"))
        ),
        (0, 0),
    )
    return Work(
        id=id_,
        state=state,
        words=max(words, key=len, default="")[:6000],
        model=title(models[0]) if models else "",
        of=title(models[0]) if models else "",
        use=_use(models[0]) if models else "image",
        at=_time(extra.get("create_time")) if isinstance(extra, dict) else None,
        width=size[0],
        height=size[1],
        seed=seed_of(nodes),
        edits=any(each.get("class_type") == "LoadImage" for each in nodes.values()),
        repeats=True,
        **_by(extra),
    )


def _past(told: dict[str, Any], files: list[dict[str, str]]) -> Work:
    status = told.get("status") or {}
    went = status.get("status_str") == "success"
    said = {name: each for name, each in status.get("messages", ())}
    ends = ("execution_success", "execution_error", "execution_interrupted")
    end = next((said[name].get("timestamp") for name in ends if name in said), None)
    problem = ""
    if not went:
        why = said.get("execution_error", {}).get("exception_message", "")
        problem = "it was stopped" if "execution_interrupted" in said else why.strip()[:300]
    begun = told["prompt"][3].get("create_time") if isinstance(told["prompt"][3], dict) else None
    return _work(told["prompt"], "done" if went else "failed").model_copy(
        update={
            "finished": _time(end) or _time(begun) or now(),
            "files": len(files),
            "problem": problem,
        }
    )


def _files(outputs: dict[str, Any]) -> list[dict[str, str]]:
    return [
        {name: str(each[name]) for name in ("filename", "subfolder", "type")}
        for output in outputs.values()
        for kind in ("images", "gifs", "videos")
        for each in output.get(kind, ())
    ]


def _why(body: bytes) -> str:
    """In its words, without the parts of the workflow that it repeats."""
    try:
        told = json.loads(body)
        nodes = (told.get("node_errors") or {}).values()
        said = next((one["message"] for each in nodes for one in each.get("errors", ())), "")
        return (said or told["error"]["message"])[:300]
    except ValueError, KeyError, TypeError, AttributeError:
        return "it does not say why"
