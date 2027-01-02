"""Touchstone as an MCP server, for asking about it from another assistant.

It offers what `permissions.mcp` allows: reading, and starting a rehearsal. It
can never publish, approve or close.
"""

from collections.abc import Callable

from mcp.server import MCPServer
from mcp.server.mcpserver.exceptions import ToolError

from touchstone import results, runner
from touchstone.config import ConfigError
from touchstone.permissions import Action, PermissionDenied
from touchstone.steps.tools import Tools


def build(tools: Tools) -> MCPServer:
    server = MCPServer(
        "touchstone-console",
        instructions="What Touchstone found in this repository, and what became of it.",
        log_level="ERROR",
    )

    may = tools.config.permissions.actions("mcp")

    def offer(action: Action) -> Callable[[Callable[..., str]], object]:
        """Show a tool only if it may be used."""
        return server.tool(structured_output=False) if action in may else lambda tool: tool

    @offer("read")
    def list_runs(limit: int = 20) -> str:
        """The latest runs: when, which loop, and how each ended."""
        rows = tools.journal.runs(max(1, min(limit, 100)))
        lines = [
            f"{row['id']} {row['started']} {row['loop']}:"
            f" {row['outcome'] or 'running'} ({row['detail'] or 'no detail'})"
            for row in rows
        ]
        return "\n".join(lines) or "there are no runs yet"

    @offer("read")
    def show_run(run: str) -> str:
        """What one run did, step by step, with models, prices and tool calls."""
        return "\n".join(describe(tools, run)) or f"there is no run {run}"

    @offer("read")
    def list_findings(state: str = "") -> str:
        """Every defect found so far, optionally only those in one state such as `waiting`."""
        found = [known for known in tools.journal.known() if state in ("", known.state)]
        lines = [
            f"{known.title} [{known.state}: {known.reason}] in {', '.join(known.paths)}"
            + (f", pull request {known.pull}" if known.pull else "")
            for known in found
        ]
        return "\n".join(lines) or "no finding matches"

    @offer("read")
    def show_results(days: int = 30) -> str:
        """What each loop came to: merged and declined pull requests, and what was used."""
        return "\n".join(results.describe(results.measure(tools.journal, days), days))

    @offer("read")
    def search_history(query: str) -> str:
        """Search earlier findings, reasons for declining them, and project documents."""
        found = tools.memory.search(query)
        return "\n\n".join(f"[{p.kind}] {p.title}\n{p.body}" for p in found) or "nothing matches"

    @offer("rehearse")
    def rehearse(loop: str) -> str:
        """Look for one defect and prove a fix without publishing. Takes minutes and costs quota."""
        try:
            state = runner.start(tools, loop, rehearsal=True)
        except (ConfigError, runner.Busy, PermissionDenied) as error:
            raise ToolError(str(error)) from None
        return f"{state['run']} {state['outcome']}: {state['detail']}"

    return server


def describe(tools: Tools, run: str) -> list[str]:
    """One line for each step of a run, and one below it for each kind of tool call."""
    lines = []
    for row in tools.journal.steps(run)[run]:
        lines.append(
            f"{row['name']:<10} {row['result']:<10} {row['seconds']:7.1f}s  {row['detail']}"
        )
        if row["brief"] is None:
            continue
        cost = "unknown" if row["cost"] is None else f"${row['cost']:.2f}"
        tokens = f"{row['tokens_in'] or 0} in, {row['tokens_out'] or 0} out"
        lines.append(f"{'':<10} {row['model']}, brief {row['brief']}, {cost}, {tokens}")
        for call in tools.journal.calls(row["id"]):
            refused = f"  refused: {call['refusal']}" if call["refusal"] else ""
            lines.append(
                f"{'':<10}   {call['tool']} {call['target']} {call['seconds']:.1f}s{refused}"
            )
    return lines
