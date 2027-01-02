"""Find one defect, prove it, and offer the fix as a pull request."""

import argparse
import getpass
import json
import os
import re
import sys
from pathlib import Path
from typing import Any, get_args

import uvicorn
from pydantic import TypeAdapter

from touchstone import (
    __version__,
    adopting,
    choices,
    choosing,
    ci_agents,
    ci_deeds,
    ci_pages,
    console,
    onboarding,
    outside,
    own_icons,
    panel,
    planned,
    pulling,
    reporting,
    results,
    runner,
    service,
    serving,
    setup,
    trace,
    watching,
)
from touchstone.config import ConfigError
from touchstone.control import drawing
from touchstone.control import settings as control_settings
from touchstone.control.routes import Control, routes
from touchstone.evaluation import measure
from touchstone.gate import Gate
from touchstone.journal import FINE
from touchstone.machine import (
    adopted,
    checkout_for,
    configuration,
    log_for,
    state_directory,
    states_directory,
)
from touchstone.permissions import PROTECTED, SECRET, Actor, Channel, Role
from touchstone.providers import Providers, environments
from touchstone.steps.observe import learn
from touchstone.steps.searching import standing
from touchstone.steps.tools import State, Tools
from touchstone.usage import Usage

_UNITS = {"m": 60, "h": 3600, "d": 86400}


def _run(arguments: argparse.Namespace, tools: Tools) -> int:
    if arguments.export and not arguments.dry_run:
        raise ConfigError("--export belongs to --dry-run; a real run publishes by itself")
    state = runner.start(tools, arguments.loop, rehearsal=arguments.dry_run)
    if arguments.export and state["outcome"] == "rehearsed":
        runner.export(state, arguments.export)
    return _report(state)


def _publish(arguments: argparse.Namespace, tools: Tools) -> int:
    return _report(runner.publish_exported(tools, arguments.file))


def _answer(arguments: argparse.Namespace, tools: Tools) -> int:
    waiting = runner.waiting(tools, arguments.run)
    print(f"{waiting['published']['url']}\n{waiting['detail']}")
    if tools.actor.channel == "terminal":
        # Typed out, so that an approval is never one key pressed too many.
        number = str(waiting["published"]["number"])
        if input(f"Type {number} to {arguments.decision} this pull request: ").strip() != number:
            print("nothing was done")
            return 1
    return _report(runner.answer(tools, arguments.run, arguments.decision, arguments.reason))


def _resume(arguments: argparse.Namespace, tools: Tools) -> int:
    return _report(runner.resume(tools, arguments.run))


def _follow_up(arguments: argparse.Namespace, tools: Tools) -> int:
    if arguments.export and not arguments.dry_run:
        raise ConfigError("--export belongs to --dry-run; a real run publishes by itself")
    state = runner.follow_up(tools, rehearsal=arguments.dry_run)
    if state is None:
        print("no open pull request needs anything")
        return 0
    if arguments.export and state["outcome"] == "rehearsed":
        runner.export(state, arguments.export)
    return _report(state)


def _watch(arguments: argparse.Namespace, projects: list[Tools]) -> int:
    """Run the loops in turn, and take up pull requests again, until somebody stops it."""
    watching.watch(
        projects, arguments.every, lambda state: _report(state) == 0, tuple(arguments.loops)
    )
    # It gave up on purpose, so the system that keeps it running has to leave it.
    return 0


def _adopted(actor: Actor) -> list[Tools]:
    """The projects of this machine. One that cannot be read does not stop the others."""
    found = []
    for root in adopted():
        try:
            found.append(runner.assemble(root, actor))
        except ConfigError as error:
            print(f"touchstone: {error}", file=sys.stderr)
    if not found:
        raise ConfigError("no project was adopted here; `touchstone adopt owner/name` does it")
    return found


def _adopt(arguments: argparse.Namespace) -> int:
    """Make a project this machine's to work on, without a change to the project."""
    settings = adopting.adopt(arguments.project, merges=arguments.merge, alone=arguments.alone)
    print(f"{arguments.project} is kept in {checkout_for(arguments.project)}")
    print(f"its settings are in {settings}", flush=True)
    tools = runner.assemble(checkout_for(arguments.project), _actor("adopt"))
    found = [(name, problem) for name, problem in onboarding.problems(tools) if problem]
    if not found:
        print("trying its tests in the sandbox", flush=True)
        problem = adopting.trial(tools)
        found = [("tests", problem)] if problem else []
    for name, problem in found:
        print(f"{name:<10} {problem}")
    if not found:
        print("ready: `touchstone watch --all` works on it")
    return 1 if found else 0


def _task(arguments: argparse.Namespace, tools: Tools) -> int:
    task = runner.set_task(tools, arguments.text)
    print(f"{task.id}  waits for touchstone watch")
    return 0


def _report(state: State) -> int:
    print(f"{state['run']}  {state['outcome']}: {state['detail']}", flush=True)
    if state.get("published"):
        print(state["published"]["url"])
    if state["outcome"] == "waiting":
        print(f"Decide with: touchstone answer {state['run']} approve|close")
    if state["outcome"] in ("error", "paused"):
        print(f"Continue with: touchstone resume {state['run']}")
    return 0 if state["outcome"] in FINE else 1


def _runs(arguments: argparse.Namespace, tools: Tools) -> int:
    print("started                   run           outcome       seconds   cost     tokens")
    for row in tools.journal.runs(arguments.limit):
        cost = "unknown" if row["cost"] is None else f"${row['cost']:.2f}"
        tokens = (row["tokens_in"] or 0) + (row["tokens_out"] or 0)
        print(
            f"{row['started'][:19]}Z      {row['id']}  {row['outcome'] or 'running':<12}"
            f"  {row['seconds'] or 0:7.1f}   {cost:<7}  {tokens}"
        )
    return 0


def _coverage(arguments: argparse.Namespace, tools: Tools) -> int:
    """How far each loop has got with the code as it is on the remote now."""
    base = tools.workspace.fetch()
    for loop in sorted(tools.config.loop):
        if tools.config.loop[loop].source == "checks":
            continue
        found = standing(tools, loop, base)
        total = found.searched + len(found.left)
        share = f"{found.searched / total:.0%}" if total else "nothing to search"
        print(f"{loop:<12} {found.searched} of {total} files searched ({share})")
        for path in found.left[: arguments.limit]:
            print(f"  next  {path}")
    return 0


def _results(arguments: argparse.Namespace, tools: Tools) -> int:
    learn(tools)
    measured = results.measure(tools.journal, arguments.days)
    if arguments.json:
        print(json.dumps(measured, indent=2))
    else:
        print("\n".join(results.describe(measured, arguments.days)))
    return 0


def _show(arguments: argparse.Namespace, tools: Tools) -> int:
    lines = console.describe(tools, arguments.run)
    if not lines:
        raise ConfigError(f"there is no run {arguments.run}")
    print("\n".join(lines))
    return 0


def _permissions(arguments: argparse.Namespace, tools: Tools) -> int:
    rules = tools.config.permissions
    if arguments.path:
        for path in arguments.path:
            read, change = rules.files.why_not_read(path), rules.files.why_not_change(path)
            person = "a person looks" if rules.files.is_protected(path) else "no person needed"
            print(path)
            print(f"  read    {read or 'yes'}")
            print(f"  change  {change or f'yes, {person}'}")
        return 0
    for role in get_args(Role):
        print(f"{role:<11} {', '.join(rules.tools(role))}")
    for channel in get_args(Channel):
        print(f"{channel:<11} {', '.join(rules.actions(channel)) or 'nothing'}")
    named = ", ".join(rules.approvers) or "every account"
    print(f"approvers   {named} with {rules.approver_level} permission on GitHub")
    for name, patterns in rules.files:
        print(f"{name:<11} {', '.join(patterns) or '-'}")
    print(f"built in    never read: {', '.join(SECRET)}")
    print(f"            always a person: {', '.join(p for p in PROTECTED if p not in SECRET)}")
    return 0


def _audit(arguments: argparse.Namespace, tools: Tools) -> int:
    if arguments.verify:
        broken = tools.audit.broken()
        print("every entry is as it was written" if broken is None else f"entry {broken} is wrong")
        return 0 if broken is None else 1
    for row in tools.audit.entries(arguments.limit, refused=arguments.refused):
        answer = "allowed" if row["allowed"] else "REFUSED"
        print(
            f"{row['at'][:19]}Z  {answer}  {row['channel']}/{row['actor']}"
            f"  {row['action']} {row['target']}" + (f"  ({row['reason']})" if row["reason"] else "")
        )
    return 0


def _service(arguments: argparse.Namespace, tools: Tools) -> int:
    root = runner.repository(arguments.repository)
    command = ("--repository", str(root), "watch", "--every", arguments.every)
    name = tools.config.project.repository.replace("/", ".")
    print(service.describe(name, command, tools.journal.path.parent / "watch.log"))
    return 0


def _serve(arguments: argparse.Namespace) -> int:
    """Answer the app until somebody stops it. About several projects, so not with one's tools."""
    given = tuple(
        dict.fromkeys(
            runner.repository(path)
            for path in arguments.checkouts or ([] if arguments.all else [Path.cwd()])
        )
    )
    roots = tuple(dict.fromkeys((*given, *(adopted() if arguments.all else ()))))
    if not arguments.allow and not arguments.local:
        raise ConfigError("name who may look with --allow, or use --local for this machine alone")
    places = {state_directory(configuration(root)) for root in roots}
    if len(places) < len(roots):
        raise ConfigError("two of these projects keep their state in the same place")
    if arguments.service:
        command = ["serve", *map(str, given), "--port", str(arguments.port)]
        command += ["--all"] if arguments.all else []
        for option, values in (("--allow", arguments.allow), ("--actions", arguments.actions)):
            command += [part for value in values for part in (option, value)]
        for name, repositories in arguments.project:
            command += ["--project", f"{name}={','.join(repositories)}"]
        command += ["--local"] if arguments.local else []
        log = min(places).parent / "serve.log"
        print(service.describe("serve", command, log))
        return 0
    grouped = [repository for _, each in arguments.project for repository in each]
    names = [name for name, _ in arguments.project]
    if len(set(grouped)) < len(grouped) or len(set(names)) < len(names):
        raise ConfigError("a repository belongs to one project, and a project is named once")
    desk = serving.Desk(roots, tuple(arguments.actions), dict(arguments.project))
    gate = Gate(tuple(arguments.allow), local=arguments.local)
    machines = control_settings.load()
    control = Control(machines, states_directory() / "control.sqlite")
    where = environments(machines.machines, control.machines.shells())
    usage = Usage(
        states_directory() / "usage.sqlite",
        tuple(Path(each) if each else Path.home() / ".claude" for each in choices.homes().values()),
        here=where[0].machine,
        others={each.machine: each.shell for each in where if each.shell},
    )
    usage.begin()
    providers = Providers(where)

    def changed(provider: str, machine: str) -> None:
        providers.forget(provider, machine)
        control.sessions.forget(machine)

    control.programs.changed = changed
    control.lately.add("github", desk.actions)
    control.lately.add("providers", providers)
    more = (
        *routes(control, gate),
        *drawing.routes(control, gate),
        *planned.routes(control, gate),
        *reporting.routes(desk, control, usage, gate),
        *pulling.routes(desk, control, gate),
        *ci_pages.routes(desk, gate),
        *ci_agents.routes(desk, control, providers, gate),
        *ci_deeds.routes(desk, control, gate),
        *outside.routes(desk, control, gate),
        *own_icons.routes(control, gate),
        *choosing.routes(desk, providers, usage, gate),
    )
    app = serving.build(desk, gate, more)
    control.lately.begin()
    # Behind the process that holds the port, which says for itself where it answers.
    place: dict[str, Any] = {"uds": str(arguments.socket)}
    if arguments.socket is None:
        place = {"host": serving.HOST, "port": arguments.port}
        print(f"answering on http://{serving.HOST}:{arguments.port}", flush=True)
    try:
        # Films and sound are small already, and to make them smaller again only takes time.
        uvicorn.run(
            app,
            **place,
            log_level="warning",
            access_log=False,
            ws_per_message_deflate=False,
            # An answer that waits for news, or a screen that is looked at, would keep it here.
            timeout_graceful_shutdown=1,
        )
    finally:
        control.lately.write()
        control.simulators.close()
        if control.ear:
            control.ear.close()
    return 0


def _mcp(arguments: argparse.Namespace, tools: Tools) -> int:
    console.build(tools).run("stdio")
    return 0


def _doctor(arguments: argparse.Namespace, tools: Tools) -> int:
    found = onboarding.problems(tools)
    for name, problem in found:
        print(f"{name:<10} {problem or 'ok'}")
    return 1 if any(problem for _, problem in found) else 0


def _eval(arguments: argparse.Namespace, tools: Tools) -> int:
    config = tools.config
    trials = []
    try:
        for trial in measure.measure(
            arguments.kind,
            tools.engine,
            config.model,
            config.sandbox.kind,
            state_directory(config),
            only=tuple(arguments.case),
            trials=arguments.trials,
        ):
            trials.append(trial)
            mark = "pass" if trial.passed else "FAIL"
            print(f"{mark}  {trial.case:<28} {trial.answer}: {trial.detail}", flush=True)
    except ValueError as error:
        raise ConfigError(str(error)) from None
    measured = measure.report(arguments.kind, config.model, trials)
    cost = "unknown" if measured["cost"] is None else f"${measured['cost']:.2f}"
    print(f"{measured['passed']} of {measured['tried']} right, {cost}, {measured['tokens']} tokens")
    if arguments.out:
        measure.save(arguments.out, measured)
    if arguments.against:
        changes = measure.compare(json.loads(arguments.against.read_text()), measured)
        print("\n".join(changes) or "no case changed")
        return 1 if any(line.startswith("WORSE") for line in changes) else 0
    return 0


def _repository(text: str) -> str:
    if not re.fullmatch(r"[\w.-]+/[\w.-]+", text):
        raise argparse.ArgumentTypeError("write it like owner/name")
    return text


def _repositories(text: str) -> str:
    if not re.fullmatch(r"[\w.-]+/([\w.-]+|\*)", text):
        raise argparse.ArgumentTypeError("write it like owner/name, or owner/* for all of them")
    return text


def _project(text: str) -> tuple[str, tuple[str, ...]]:
    """`Name=owner/one,owner/two`."""
    name, _, rest = text.partition("=")
    repositories = tuple(part.strip() for part in rest.split(","))
    if not name.strip() or not all(re.fullmatch(r"[\w.-]+/[\w.-]+", each) for each in repositories):
        raise argparse.ArgumentTypeError("write it like Name=owner/one,owner/two")
    return name.strip(), repositories


def _interval(text: str) -> int:
    found = re.fullmatch(r"(\d+)([mhd])", text)
    seconds = int(found.group(1)) * _UNITS[found.group(2)] if found else 0
    if seconds < 60:
        raise argparse.ArgumentTypeError("write it like 30m, 4h or 1d")
    return seconds


def _written_interval(text: str) -> str:
    """Checked like an interval, and kept as written for somebody else to read."""
    _interval(text)
    return text


def _panel(arguments: argparse.Namespace) -> int:
    """Answers in JSON, for the app on this Mac."""
    what, about = arguments.what, arguments.about
    if what in ("state", "sharing", "conditions"):
        told: Any = getattr(panel, what)()
    elif what == "repair":
        told = panel.repair(TypeAdapter(panel.Repair).validate_python(about))
    elif what == "change":
        told = panel.change(about or panel.MACHINE, panel.given(sys.stdin.read()))
    else:
        name = TypeAdapter(panel.Service).validate_python(about)
        if what == "arguments":
            told = panel.start_with(name, json.loads(sys.stdin.read()), _parser().parse_args)
        else:
            told = panel.restart(name) if what == "restart" else panel.stop(name)
    print(TypeAdapter(Any).dump_json(told).decode())
    return 0


def _parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="touchstone", description=__doc__)
    parser.add_argument("--version", action="version", version=f"%(prog)s {__version__}")
    parser.add_argument("--repository", type=Path, default=Path.cwd(), help="default: here")
    commands = parser.add_subparsers(dest="command", required=True)

    commands.add_parser("init", help="write a first touchstone.toml")

    setting = commands.add_parser(
        "setup", help="get this machine and your phone ready, step by step; asks before it changes"
    )
    setting.add_argument("--port", type=int, default=setup.PORT)

    panel_ = commands.add_parser("panel", help="what the app on this Mac shows and changes")
    panel_.add_argument(
        "what",
        choices=(
            *("state", "sharing", "conditions"),
            *("repair", "change", "arguments", "restart", "stop"),
        ),
    )
    panel_.add_argument("about", nargs="?", default="")

    doctor = commands.add_parser("doctor", help="check the login, the sandbox and GitHub")
    doctor.set_defaults(handler=_doctor)

    run = commands.add_parser("run", help="look for one defect now")
    run.add_argument("loop", help="which loop, by its [loop.*] name")
    run.add_argument("--dry-run", action="store_true", help="do everything except publish")
    run.add_argument("--export", type=Path, help="with --dry-run: keep the change in this file")
    run.set_defaults(handler=_run)

    task = commands.add_parser("task", help="set a task, which `watch` carries out next")
    task.add_argument("text", help="what is to be done, in your own words")
    task.set_defaults(handler=_task)

    follow = commands.add_parser(
        "follow-up", help="deal with failed checks and comments on an open pull request"
    )
    follow.add_argument("--dry-run", action="store_true", help="do everything except publish")
    follow.add_argument("--export", type=Path, help="with --dry-run: keep the result in this file")
    follow.set_defaults(handler=_follow_up)

    publish = commands.add_parser("publish", help="publish a change that --export kept")
    publish.add_argument("file", type=Path)
    publish.set_defaults(handler=_publish)

    permissions = commands.add_parser("permissions", help="who and what may do what")
    permissions.add_argument("path", nargs="*", help="explain what models may do with these")
    permissions.set_defaults(handler=_permissions)

    audit = commands.add_parser("audit", help="who was allowed or refused what")
    audit.add_argument("--limit", type=int, default=50)
    audit.add_argument("--refused", action="store_true", help="only what was refused")
    audit.add_argument("--verify", action="store_true", help="check that no entry was altered")
    audit.set_defaults(handler=_audit)

    service_ = commands.add_parser("service", help="print a system service that runs `watch`")
    service_.add_argument(
        "--every", type=_written_interval, default="4h", help="pause between runs"
    )
    service_.add_argument("--all", action="store_true", help="for every project that was adopted")
    service_.set_defaults(handler=_service)

    serve = commands.add_parser("serve", help="let the phone app see what is going on")
    serve.add_argument("checkouts", nargs="*", type=Path, help="projects to show; default: here")
    serve.add_argument(
        "--allow", action="append", default=[], help="a Tailscale login that may look; repeatable"
    )
    serve.add_argument(
        "--actions",
        action="append",
        default=[],
        type=_repositories,
        help="also show the GitHub Actions of owner/name, or of owner/*; repeatable",
    )
    serve.add_argument(
        "--project",
        action="append",
        default=[],
        type=_project,
        metavar="NAME=REPOSITORY,...",
        help="show these repositories as one project; repeatable",
    )
    serve.add_argument("--all", action="store_true", help="also every project that was adopted")
    serve.add_argument("--local", action="store_true", help="answer programs here without a login")
    serve.add_argument("--port", type=int, default=setup.PORT)
    serve.add_argument("--socket", type=Path, help=argparse.SUPPRESS)
    serve.add_argument("--service", action="store_true", help="print a system service instead")

    watch = commands.add_parser("watch", help="keep running: the loops in turn, and follow-ups")
    watch.add_argument("loops", nargs="*", help="default: every loop")
    watch.add_argument("--every", type=_interval, default="4h", help="pause between runs")
    watch.add_argument("--all", action="store_true", help="every project that was adopted")

    adopt = commands.add_parser(
        "adopt", help="work on a project of GitHub, with settings kept on this machine"
    )
    adopt.add_argument("project", type=_repository, metavar="owner/name")
    adopt.add_argument(
        "--merge", action="store_true", help="merge what needs no decision once its checks pass"
    )
    adopt.add_argument(
        "--alone", action="store_true", help="ask nobody: merge whatever passes every check"
    )

    answer = commands.add_parser("answer", help="decide about a change that waits for you")
    answer.add_argument("run")
    answer.add_argument("decision", choices=("approve", "close"))
    answer.add_argument("--reason", default="", help="kept, and told to later runs")
    answer.set_defaults(handler=_answer)

    resume = commands.add_parser("resume", help="continue a run that was cut short")
    resume.add_argument("run")
    resume.set_defaults(handler=_resume)

    runs = commands.add_parser("runs", help="what the latest runs did, and what they took")
    runs.add_argument("--limit", type=int, default=20)
    runs.set_defaults(handler=_runs)

    coverage = commands.add_parser("coverage", help="which code each loop has searched")
    coverage.add_argument("--limit", type=int, default=10, help="how many unsearched files to name")
    coverage.set_defaults(handler=_coverage)

    measured = commands.add_parser("results", help="what became of the pull requests, and the use")
    measured.add_argument("--days", type=int, default=30)
    measured.add_argument("--json", action="store_true")
    measured.set_defaults(handler=_results)

    show = commands.add_parser("show", help="one run step by step, with every tool call")
    show.add_argument("run")
    show.set_defaults(handler=_show)

    mcp = commands.add_parser("mcp", help="serve runs and findings to another assistant")
    mcp.set_defaults(handler=_mcp)

    evaluate = commands.add_parser("eval", help="measure the models on known cases; uses quota")
    evaluate.add_argument("kind", choices=("review", "repair"))
    evaluate.add_argument("--case", action="append", default=[], help="only this one; repeatable")
    evaluate.add_argument("--trials", type=int, default=1)
    evaluate.add_argument("--out", type=Path, help="keep the report as JSON")
    evaluate.add_argument("--against", type=Path, help="compare with an earlier report")
    evaluate.set_defaults(handler=_eval)
    return parser


def _actor(command: str) -> Actor:
    """Who asks. Without a terminal it is a program, also when a person started that."""
    name = os.environ.get("GITHUB_ACTOR") or getpass.getuser()
    if command == "mcp":
        return Actor(channel="mcp", name=name)
    alone = command == "watch" or bool(os.environ.get("CI")) or not sys.stdin.isatty()
    return Actor(channel="unattended" if alone else "terminal", name=name)


def main(argv: list[str] | None = None) -> int:
    arguments = _parser().parse_args(argv)
    try:
        if arguments.command == "setup":
            return setup.go_through(setup.at_the_terminal(), port=arguments.port)
        if arguments.command == "panel":
            return _panel(arguments)
        if arguments.command == "serve":
            return _serve(arguments)
        if arguments.command == "service" and arguments.all:
            command = ("watch", "--all", "--every", arguments.every)
            print(service.describe("watch", command, log_for("watch")))
            return 0
        if arguments.command == "adopt":
            return _adopt(arguments)
        if arguments.command == "watch":
            trace.start()
            actor = _actor("watch")
            if arguments.all:
                return _watch(arguments, _adopted(actor))
            return _watch(
                arguments, [runner.assemble(runner.repository(arguments.repository), actor)]
            )
        root = runner.repository(arguments.repository)
        if arguments.command == "init":
            print(f"wrote {onboarding.write(root)}; check it, then run `touchstone doctor`")
            return 0
        trace.start()
        return arguments.handler(arguments, runner.assemble(root, _actor(arguments.command)))
    except (ConfigError, runner.Busy, RuntimeError) as error:
        print(f"touchstone: {error}", file=sys.stderr)
        return 2
    except KeyboardInterrupt:
        return 130


if __name__ == "__main__":
    raise SystemExit(main())
