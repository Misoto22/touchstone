"""Find one defect, prove it, and offer the fix as a pull request."""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

from touchstone import __version__, runner
from touchstone.config import ConfigError

#: Outcomes that leave nothing wrong. Everything else needs a look, and says so
#: to a scheduler through the exit code.
FINE = ("clean", "proposed", "waiting", "rehearsed", "duplicate", "refuted", "closed")


def _run(arguments: argparse.Namespace, tools: runner.Tools) -> int:
    return _report(runner.start(tools, arguments.loop, rehearsal=arguments.dry_run))


def _answer(arguments: argparse.Namespace, tools: runner.Tools) -> int:
    return _report(runner.answer(tools, arguments.run, arguments.decision, arguments.reason))


def _resume(arguments: argparse.Namespace, tools: runner.Tools) -> int:
    return _report(runner.resume(tools, arguments.run))


def _report(state: runner.State) -> int:
    print(f"{state['run']}  {state['outcome']}: {state['detail']}")
    if state.get("published"):
        print(state["published"]["url"])
    if state["outcome"] == "waiting":
        print(f"Decide with: touchstone answer {state['run']} approve|close")
    if state["outcome"] == "error":
        print(f"See: touchstone runs. Continue with: touchstone resume {state['run']}")
    return 0 if state["outcome"] in FINE else 1


def _runs(arguments: argparse.Namespace, tools: runner.Tools) -> int:
    print("started                   run           outcome       seconds   cost     tokens")
    for row in tools.journal.runs(arguments.limit):
        cost = "unknown" if row["cost"] is None else f"${row['cost']:.2f}"
        tokens = (row["tokens_in"] or 0) + (row["tokens_out"] or 0)
        print(
            f"{row['started'][:19]}Z      {row['id']}  {row['outcome'] or 'running':<12}"
            f"  {row['seconds'] or 0:7.1f}   {cost:<7}  {tokens}"
        )
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="touchstone", description=__doc__)
    parser.add_argument("--version", action="version", version=f"%(prog)s {__version__}")
    parser.add_argument("--repository", type=Path, default=Path.cwd(), help="default: here")
    commands = parser.add_subparsers(dest="command", required=True)

    run = commands.add_parser("run", help="look for one defect now")
    run.add_argument("loop", help="which loop, by its [loop.*] name")
    run.add_argument("--dry-run", action="store_true", help="do everything except publish")
    run.set_defaults(handler=_run)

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

    arguments = parser.parse_args(argv)
    try:
        tools = runner.assemble(runner.repository(arguments.repository))
        return arguments.handler(arguments, tools)
    except (ConfigError, runner.Busy) as error:
        print(f"touchstone: {error}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
