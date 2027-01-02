"""Machines, simulators and builds over HTTP, for the phone app."""

import threading
from collections.abc import Callable, Iterable
from functools import partial
from pathlib import Path
from typing import Any

from pydantic import ValidationError
from starlette.requests import Request
from starlette.responses import JSONResponse, Response
from starlette.routing import BaseRoute, Route, WebSocketRoute
from starlette.websockets import WebSocket

from touchstone import __version__, choices, kit, lasting, shelf
from touchstone.audit import Audit
from touchstone.choices import Usual
from touchstone.config import ConfigError
from touchstone.control import files
from touchstone.control.automations import Automations
from touchstone.control.builds import Builds
from touchstone.control.ci import Change, Runners
from touchstone.control.dictating import dictate
from touchstone.control.flowing import flow
from touchstone.control.hearing import Ear
from touchstone.control.jobs import Jobs
from touchstone.control.labels import Label
from touchstone.control.laying import Laying
from touchstone.control.local import Local
from touchstone.control.machines import Machines
from touchstone.control.mail import Mailbox
from touchstone.control.outbox import Outbox, Rewrite
from touchstone.control.post import Post
from touchstone.control.programs import Answer, Programs
from touchstone.control.programs import Wish as ProgramWish
from touchstone.control.screens import Screens
from touchstone.control.sent import MOST, Sent
from touchstone.control.sessions import Begin, Sessions, Talk, Verdict
from touchstone.control.settings import Settings
from touchstone.control.simulators import New, Simulators, Wish
from touchstone.control.terminals import COMMAND, Size, serve
from touchstone.control.trees import Away, Worktrees
from touchstone.control.uses import Looker
from touchstone.control.vitals import Watch
from touchstone.gate import FILE, LOGIN, Gate, wished
from touchstone.lately import Lately
from touchstone.permissions import Actor
from touchstone.records import Record
from touchstone.studios.keys import Keys
from touchstone.studios.places import Places

#: Pixels across a picture of a screen.
_NARROW, _WIDE, _USUAL = 200, 1400, 600
#: And at most across one that was sent along, which may be looked at closely.
_LARGE = 2800
#: Bytes of what is said, which may be a long text that was put in.
_SAID = 600_000

#: What is done on a simulator so often that it would bury everything else in the audit.
_UNTOLD = ("touch", "type", "press")


class Build(Record):
    app: str
    simulator: str


class Update(Record):
    source: str
    #: Empty: everything of that source.
    name: str = ""


class Control:
    def __init__(self, settings: Settings, audit: Path) -> None:
        self.settings = settings
        self._audit, self._path = Audit(audit), audit
        self.jobs = Jobs()
        self.machines = Machines(settings.machines, self.jobs)
        self.watch = Watch(self.machines.shells())
        self.watch.begin()
        self.looker = Looker(self.machines.shells())
        self.local = Local(settings.machines, self.machines.shells())
        self.pictures = Places(
            settings.machines,
            self.local,
            self.machines.bridge,
            audit.with_name("pictures"),
            Keys(audit.with_name("keys")),
        )
        here = frozenset(id_ for id_, each in settings.machines.items() if not each.host)
        self.programs = Programs(self.machines.shells(), here, self.jobs)
        self.sent = Sent(audit.with_name("sent"))
        self.sessions = Sessions(
            settings.machines, self.machines.shells(), self.sent, self.local.holds
        )
        self.laying = Laying(self.sessions, tuple(settings.machines) if settings.sessions else ())
        self.trees = Worktrees(tuple(settings.machines), self.sessions)
        self.outbox = Outbox(
            audit.with_name("outbox.sqlite"),
            self.sessions.begin,
            self.sessions.holds,
            self.sessions.rests,
        )
        self.automations = Automations(
            audit.with_name("automations.sqlite"), self.sessions, self.outbox, self.note
        )
        is_on = settings.sessions and settings.talk != "off"
        mailbox = Mailbox(audit.with_name("mail.sqlite"))
        self.post = Post(mailbox, self.sessions, self.outbox, self.note, is_on=is_on)
        if settings.sessions:
            self.outbox.begin()
            self.automations.begin()
            self.post.begin(tuple(settings.machines))
        self.screens = Screens(self.machines)
        speech = settings.dictation
        self.ear = Ear(speech.python, speech.model) if speech else None
        #: Names that nobody could spell who only hears them. Set by who knows.
        self.names: Callable[[], Iterable[str]] = tuple
        self.runners = Runners(settings.ci, self.jobs) if settings.ci else None
        self.simulators = Simulators(self.jobs)
        self.builds = Builds(settings.code, self.simulators, self.jobs)
        #: What is told at once after a restart.
        self.lately = Lately(audit.with_name("lately"))
        for name, member in {
            "machines": self.machines,
            "uses": self.looker,
            "local": self.local,
            "pictures": self.pictures,
            "sessions": self.sessions,
            "trees": self.trees,
            "simulators": self.simulators.known,
            "apps": self.builds,
        }.items():
            self.lately.add(name, member)
        if self.runners:
            self.lately.add("ci", self.runners)
        if any(each.automatic for each in settings.machines.values()):
            threading.Thread(target=self.machines.keep_up, daemon=True, name="nightly").start()

    def note(self, by: str, action: str, target: str) -> None:
        self._audit.record(Actor(channel="app", name=by), action, target)

    def place(self, name: str) -> Path:
        """Where somebody else keeps something, beside what is kept here."""
        return self._path.with_name(name)

    def provider(self, machine: str, chosen: str) -> str:
        """Who works where nobody was chosen."""
        return chosen or choices.usual(machine).provider

    def _reach(self) -> dict[str, bool]:
        """What the owner has let the app reach through this machine."""
        settings = self.settings
        return {
            "sessions": settings.sessions,
            "talk": self.post.is_on,
            "screens": settings.screens,
            "terminals": settings.terminals,
            "simulators": settings.simulators,
            "dictation": settings.dictation is not None,
            "app_store": settings.app_store,
            "search_account": settings.search_account is not None,
            "cloudflare": settings.cloudflare,
            "ci": settings.ci is not None,
        }

    def told(self) -> dict[str, Any]:
        here = self.settings.simulators
        return {
            "machines": [_plain(each) for each in self.machines.states()],
            "simulators": [_plain(each) for each in self.simulators.known.of("").value or ()]
            if here
            else [],
            "apps": [_plain(each) for each in self.builds.known()] if here else [],
            "hears": self.ear is not None,
            "version": __version__,
            "reach": self._reach(),
            "jobs": [_plain(each) for each in self.jobs.told()],
        }


def routes(control: Control, gate: Gate) -> list[BaseRoute]:
    settings = control.settings

    def told(request: Request) -> dict[str, Any]:
        return control.told()

    def lasting_(request: Request) -> dict[str, Any]:
        return {"conditions": [_plain(each) for each in lasting.conditions()]}

    def systems(request: Request) -> dict[str, Any]:
        return {"systems": [_plain(each) for each in _simulators().systems()]}

    def _simulators() -> Simulators:
        if not control.settings.simulators:
            raise ConfigError("simulators are switched off in machines.toml")
        return control.simulators

    def installed(request: Request) -> dict[str, Any]:
        return {"apps": [_plain(each) for each in _simulators().apps(request.path_params["udid"])]}

    def picture(request: Request) -> Response:
        asked = request.query_params.get("width", "")
        width = min(max(int(asked), _NARROW), _WIDE) if asked.isdecimal() else _USUAL
        found = _simulators().picture(request.path_params["udid"], width)
        return Response(found, media_type="image/jpeg", headers={"Cache-Control": "no-store"})

    def shell(request: Request) -> Response:
        found = _simulators().shells.picture(request.path_params["model"])
        # Another drawing of it has another mark, which is part of the question.
        return Response(found, media_type="image/png", headers={"Cache-Control": "max-age=604800"})

    def act(request: Request, body: bytes, by: str) -> Response:
        udid, action = request.path_params["udid"], request.path_params["action"]
        wish = Wish.model_validate_json(body or b"{}")
        if action not in _UNTOLD:
            control.note(by, f"simulator {action}", udid)
        job = _simulators().act(udid, action, wish)
        return JSONResponse(_plain(job.told()), 202) if job else Response(status_code=204)

    def create(request: Request, body: bytes, by: str) -> Response:
        new = New.model_validate_json(body)
        control.note(by, "simulator create", new.name)
        return JSONResponse({"udid": _simulators().create(new)}, 201)

    def build(request: Request, body: bytes, by: str) -> Response:
        wish = Build.model_validate_json(body)
        _simulators()
        control.note(by, "build", f"{wish.app} {wish.simulator}")
        return JSONResponse(_plain(control.builds.build(wish.app, wish.simulator).told()), 202)

    def again(request: Request, _: bytes, by: str) -> Response:
        control.builds.apps(again=True)
        return Response(status_code=204)

    def survey(request: Request, _: bytes, by: str) -> Response:
        control.machines.ask(request.path_params["machine"])
        return Response(status_code=202)

    def vitals(request: Request) -> dict[str, Any]:
        return _plain(control.watch.pulse(request.path_params["machine"]))

    def uses(request: Request) -> dict[str, Any]:
        return _plain(control.looker.of(request.path_params["machine"]))

    def trees(request: Request) -> dict[str, Any]:
        _sessions()
        return _plain(control.trees.of(request.path_params["machine"]))

    def put_trees_away(request: Request, body: bytes, by: str) -> Response:
        wish, machine = Away.model_validate_json(body), request.path_params["machine"]
        _sessions()
        for each in control.trees.put_away(machine, wish.folders):
            # With the commit it was at, by which a branch can be brought back.
            control.note(by, "worktree put away", f"{machine} {each}")
        return Response(status_code=202)

    def update(request: Request, body: bytes, by: str) -> Response:
        wish, machine = Update.model_validate_json(body), request.path_params["machine"]
        control.note(by, f"update {wish.source}", f"{machine} {wish.name}".strip())
        job = control.machines.update(machine, wish.source, wish.name)
        return JSONResponse(_plain(job.told()), 202)

    def restart(request: Request, _: bytes, by: str) -> Response:
        machine = request.path_params["machine"]
        control.note(by, "restart", machine)
        return JSONResponse(_plain(control.machines.restart(machine).told()), 202)

    def program(request: Request, body: bytes, by: str) -> Response:
        at, wish = request.path_params, ProgramWish.model_validate_json(body)
        job = control.programs.do(at["machine"], at["provider"], wish)
        control.note(by, f"{wish.deed} {at['provider']}", at["machine"])
        return JSONResponse(_plain(job.told()), 202)

    def answer(request: Request, body: bytes, by: str) -> Response:
        if control.jobs.answer(request.path_params["job"], Answer.model_validate_json(body).text):
            return Response(status_code=204)
        return JSONResponse({"problem": "it does not wait for an answer"}, 409)

    def kit_(request: Request) -> dict[str, Any]:
        there = control.settings.machines if control.settings.sessions else ()
        machines = [control.sessions.kit(id_) for id_ in there]
        control.laying.follow(machines)
        kept = {"skills": shelf.told(), "folder": str(shelf.folder().parent)}
        return kit.load().model_dump(mode="json") | kept | {"machines": machines}

    def change_kit(request: Request, body: bytes, by: str) -> Response:
        wish = kit.Change.model_validate_json(body)
        if wish.turn and wish.turn.project and wish.turn.project not in control.names():
            raise ConfigError("there is no such project")
        control.note(by, "kit", wish.about)
        named = wish.take or wish.replace
        if named and named.machine not in control.settings.machines:
            raise ConfigError("there is no such machine")
        if wish.take:
            control.laying.take(wish.take.machine, wish.take.names)
        elif wish.replace:
            control.laying.bring(wish.replace.machine, wish.replace.names)
        elif wish.leave:
            shelf.remove(wish.leave)
        elif not wish.look:
            kit.change(wish)
        if not (wish.turn and wish.turn.kind == "skills"):
            # It may want a key that nobody looked for on the machines yet.
            control.laying.all()
            control.sessions.look_at_kit(again=wish.look)
        return Response(status_code=204)

    def usual(request: Request, body: bytes, by: str) -> Response:
        machine = request.path_params["machine"]
        if machine not in control.settings.machines:
            raise ConfigError("there is no such machine")
        control.note(by, "usual model", machine)
        choices.set_usual(machine, Usual.model_validate_json(body))
        return Response(status_code=204)

    def _runners() -> Runners:
        if control.runners is None:
            raise ConfigError("machines.toml names no repository for the CI")
        return control.runners

    def runners(request: Request) -> dict[str, Any]:
        return _runners().told()

    def change_runners(request: Request, body: bytes, by: str) -> Response:
        job = _runners().change(Change.model_validate_json(body))
        control.note(by, "ci", job.title)
        return JSONResponse(_plain(job.told()), 202)

    def _sessions() -> Sessions:
        if not control.settings.sessions:
            raise ConfigError("sessions are switched off in machines.toml")
        return control.sessions

    def sessions(request: Request) -> dict[str, Any]:
        waiting = [_plain(each) for each in control.outbox.told()]
        return _sessions().told() | {"waiting": waiting}

    def said(request: Request) -> dict[str, Any]:
        at, asked = request.path_params, request.query_params
        after, before = (
            int(asked[name]) if asked.get(name, "").isdecimal() else None
            for name in ("after", "before")
        )
        return _sessions().read(
            at["machine"],
            at["provider"],
            at["session"],
            after,
            before,
            wait=wished(request),
            far="far" in asked,
        )

    def use(request: Request) -> dict[str, Any]:
        at = request.path_params
        return _sessions().use(at["machine"], at["provider"], at["session"], at["use"])

    def tasks(request: Request) -> dict[str, Any]:
        at = request.path_params
        return _sessions().tasks(at["machine"], at["provider"], at["session"])

    def changes(request: Request) -> dict[str, Any]:
        at = request.path_params
        scope = "last" if request.query_params.get("scope") == "last" else "all"
        return _sessions().changes(at["machine"], at["provider"], at["session"], scope)

    def seek(request: Request) -> dict[str, Any]:
        return _sessions().seek(request.query_params.get("words", "")[:200])

    def sent_picture(request: Request) -> Response:
        at, asked = request.path_params, request.query_params.get("width", "")
        width = min(max(int(asked), _NARROW), _LARGE) if asked.isdecimal() else 0
        content, kind = _sessions().picture(
            at["machine"], at["provider"], at["session"], at["picture"], width
        )
        # Its name has a mark of what it shows, so another one has another name.
        kept = {"Cache-Control": "private, max-age=31536000, immutable"}
        return Response(
            content, media_type=kind, headers=kept | {"X-Content-Type-Options": "nosniff"}
        )

    def begin(request: Request, body: bytes, by: str) -> Response:
        wish, at = Begin.model_validate_json(body), request.path_params
        machine, session = at["machine"], at.get("session", "")
        open_ = _sessions()
        if wish.ready:
            if not (wish.after or wish.copied or wish.apart or wish.files or open_.holds(machine)):
                open_.begin(machine, wish, at.get("provider", ""), session)
            return Response(status_code=204)
        # What was said is in the session itself. Here it is enough that something was.
        control.note(by, f"session {wish.mode}", f"{machine} {session or wish.folder}")
        if machine not in control.settings.machines:
            raise ConfigError("there is no such machine")
        if wish.aside:
            # The session it is about hears nothing of it, and whoever asked is there to wait.
            made = {"id": _sessions().begin(machine, wish, at.get("provider", ""), session)}
            return JSONResponse(made, 201)
        made = control.outbox.put(machine, wish, at.get("provider", ""), session)
        if session:
            control.post.owner_spoke(machine, at["provider"], session)
        return JSONResponse(made, 201 if "id" in made else 202)

    def send_along(request: Request, body: bytes, by: str) -> Response:
        _sessions()
        name = request.query_params.get("name", "")
        control.note(by, "file sent along", f"{len(body)} bytes")
        return JSONResponse({"id": control.sent.put(name, body)}, 201)

    async def dictation(line: WebSocket) -> None:
        if control.ear is None or not gate.admits(line):
            await line.close()
            return
        await dictate(line, control.ear, control.names)

    def _may_open(line: WebSocket, is_on: bool) -> bool:
        return is_on and gate.admits(line) and line.path_params["machine"] in settings.machines

    async def screen(line: WebSocket) -> None:
        if not _may_open(line, settings.screens):
            await line.close()
            return
        by = line.headers.get(LOGIN, "this computer")
        # What is typed may be a secret, so only that somebody looked is kept, and what they opened.
        await control.screens.show(line, line.path_params["machine"], partial(control.note, by))

    async def terminal(line: WebSocket) -> None:
        if not _may_open(line, settings.terminals):
            await line.close()
            return
        asked, machine = line.query_params, line.path_params["machine"]
        try:
            size = Size.model_validate_json(asked.get("size", "{}"))
        except ValidationError:
            size = Size()
        control.note(line.headers.get(LOGIN, "this computer"), "terminal opened", machine)
        await serve(line, control.machines.by_hand(machine, COMMAND), size)

    async def written(line: WebSocket) -> None:
        at = line.path_params
        if not _may_open(line, settings.sessions):
            await line.close()
            return
        after = line.query_params.get("after", "")
        try:
            talk = Talk(provider=at["provider"], id=at["session"])
        except ValidationError:
            await line.close()
            return
        argv, script = control.sessions.flow(
            at["machine"], talk, int(after) if after.isdecimal() else 0
        )
        await flow(line, argv, script, partial(control.sessions.dressed, at["machine"]))

    def take_back(request: Request, _: bytes, by: str) -> Response:
        control.note(by, "session message taken back", request.path_params["number"])
        control.outbox.take_back(int(request.path_params["number"]))
        return Response(status_code=204)

    def mail(request: Request) -> dict[str, Any]:
        _sessions()
        at = request.path_params
        return control.post.threads(at["machine"], at["provider"], at["session"])

    def stop_mail(request: Request, _: bytes, by: str) -> Response:
        pair, is_stopped = request.path_params["pair"], request.method == "PUT"
        _sessions()
        control.note(by, f"mail {'stopped' if is_stopped else 'allowed'}", pair)
        control.post.mailbox.stop(pair, is_stopped=is_stopped)
        return Response(status_code=204)

    def rewrite(request: Request, body: bytes, by: str) -> Response:
        number, wish = int(request.path_params["number"]), Rewrite.model_validate_json(body)
        _sessions()
        control.note(by, "waiting session message changed", str(number))
        control.outbox.rewrite(number, wish)
        return Response(status_code=204)

    def commands(request: Request) -> dict[str, Any]:
        asked = request.query_params
        machine, folder = request.path_params["machine"], asked.get("folder", "")
        return _sessions().commands(machine, folder, asked.get("session", ""))

    def files_named(request: Request) -> dict[str, Any]:
        asked, machine = request.query_params, request.path_params["machine"]
        return _sessions().files(machine, asked.get("folder", ""), asked.get("words", "")[:200])

    def halt(request: Request, _: bytes, by: str) -> Response:
        at = request.path_params
        open_ = _sessions()
        control.note(by, "session stop", f"{at['machine']} {at['session']}")
        open_.stop(at["machine"], at["session"])
        return Response(status_code=204)

    def decide(request: Request, body: bytes, by: str) -> Response:
        at, said = request.path_params, Verdict.model_validate_json(body)
        what = "allowed" if said.allow else "refused"
        control.note(by, f"session question {what}", f"{at['machine']} {at['session']}")
        _sessions().answer(at["machine"], at["session"], said)
        return Response(status_code=204)

    def put_away(request: Request, _: bytes, by: str) -> Response:
        at, away = request.path_params, request.method == "PUT"
        open_ = _sessions()
        if at["machine"] not in control.settings.machines:
            raise ConfigError("there is no such machine")
        talk = Talk(provider=at["provider"], id=at["session"])
        control.note(
            by, f"session {'archive' if away else 'unarchive'}", f"{at['machine']} {talk.id}"
        )
        open_.archive.put(at["machine"], talk.provider, talk.id, away=away)
        return Response(status_code=204)

    def label(request: Request, body: bytes, by: str) -> Response:
        at, wish = request.path_params, Label.model_validate_json(body)
        open_ = _sessions()
        if at["machine"] not in control.settings.machines:
            raise ConfigError("there is no such machine")
        talk = Talk(provider=at["provider"], id=at["session"])
        control.note(by, "session label", f"{at['machine']} {talk.id}")
        open_.labels.put(at["machine"], talk.provider, talk.id, wish)
        return Response(status_code=204)

    def name(request: Request, _: bytes, by: str) -> Response:
        at = request.path_params
        talk = Talk(provider=at["provider"], id=at["session"])
        control.note(by, "session name", f"{at['machine']} {talk.id}")
        _sessions().name(at["machine"], talk)
        return Response(status_code=204)

    def stop(request: Request, _: bytes, by: str) -> Response:
        if control.jobs.stop(request.path_params["job"]):
            return Response(status_code=204)
        return JSONResponse({"problem": "it has ended"}, 409)

    one = "/v1/control/simulators/{udid}"
    machine = "/v1/control/machines/{machine}"
    talk = "/v1/sessions/{machine}/{provider}/{session}"
    return [
        *files.routes(files.Files(control.sessions), gate, control.note, settings.sessions),
        Route("/v1/control", gate.read(told)),
        Route("/v1/control/lasting", gate.read(lasting_)),
        Route("/v1/control/systems", gate.read(systems)),
        Route("/v1/control/shells/{model}", gate.guarded(shell)),
        Route("/v1/control/simulators", gate.writing(create), methods=["POST"]),
        Route(f"{one}/apps", gate.read(installed)),
        Route(f"{one}/picture", gate.guarded(picture)),
        Route(f"{one}/{{action}}", gate.writing(act), methods=["POST"]),
        WebSocketRoute("/v1/control/machines/{machine}/screen", screen),
        WebSocketRoute("/v1/control/machines/{machine}/terminal", terminal),
        Route("/v1/control/builds", gate.writing(build), methods=["POST"]),
        Route("/v1/control/apps", gate.writing(again), methods=["POST"]),
        Route(f"{machine}/survey", gate.writing(survey), methods=["POST"]),
        Route(f"{machine}/vitals", gate.read(vitals)),
        Route(f"{machine}/uses", gate.read(uses)),
        Route(f"{machine}/trees", gate.read(trees)),
        Route(f"{machine}/trees/away", gate.writing(put_trees_away), methods=["POST"]),
        Route(f"{machine}/updates", gate.writing(update), methods=["POST"]),
        Route(f"{machine}/restart", gate.writing(restart), methods=["POST"]),
        Route(f"{machine}/programs/{{provider}}", gate.writing(program), methods=["POST"]),
        Route(f"{machine}/usual", gate.writing(usual), methods=["POST"]),
        Route("/v1/control/jobs/{job}/answer", gate.writing(answer), methods=["POST"]),
        Route("/v1/kit", gate.read(kit_)),
        Route("/v1/kit", gate.writing(change_kit), methods=["POST"]),
        Route("/v1/ci", gate.read(runners)),
        Route("/v1/ci", gate.writing(change_runners), methods=["POST"]),
        WebSocketRoute("/v1/dictation", dictation),
        Route("/v1/sent", gate.writing(send_along, kind=FILE, most=MOST), methods=["POST"]),
        Route("/v1/sessions", gate.read(sessions)),
        Route("/v1/sessions/waiting/{number:int}", gate.writing(take_back), methods=["DELETE"]),
        Route(
            "/v1/sessions/waiting/{number:int}",
            gate.writing(rewrite, most=_SAID),
            methods=["PUT"],
        ),
        Route("/v1/sessions/{machine}", gate.writing(begin, most=_SAID), methods=["POST"]),
        Route("/v1/sessions/{machine}/commands", gate.read(commands)),
        Route("/v1/sessions/{machine}/files", gate.read(files_named)),
        Route("/v1/sessions/found", gate.read(seek)),
        Route(talk, gate.read(said)),
        Route(f"{talk}/changes", gate.read(changes)),
        Route(f"{talk}/uses/{{use}}", gate.read(use)),
        Route(f"{talk}/tasks", gate.read(tasks)),
        Route(f"{talk}/mail", gate.read(mail)),
        Route("/v1/mail/{pair}/stop", gate.writing(stop_mail), methods=["PUT", "DELETE"]),
        Route(talk, gate.writing(begin, most=_SAID), methods=["POST"]),
        Route(f"{talk}/pictures/{{picture}}", gate.guarded(sent_picture)),
        Route(f"{talk}/stop", gate.writing(halt), methods=["POST"]),
        WebSocketRoute(f"{talk}/flow", written),
        Route(f"{talk}/answers", gate.writing(decide), methods=["POST"]),
        Route(f"{talk}/archive", gate.writing(put_away), methods=["PUT", "DELETE"]),
        Route(f"{talk}/label", gate.writing(label), methods=["PUT"]),
        Route(f"{talk}/name", gate.writing(name), methods=["POST"]),
        Route("/v1/control/jobs/{job}", gate.writing(stop), methods=["DELETE"]),
    ]


def _plain(record: Record) -> dict[str, Any]:
    return record.model_dump(mode="json")
