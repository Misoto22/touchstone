"""Serves a `Toolbox` to the agent CLI over MCP.

The CLI starts this program and talks to it over standard input and output.
What the session did and handed in goes to two files that only the program that
started the CLI reads.
"""

import functools
import sys
from collections.abc import Callable
from pathlib import Path

from mcp.server import MCPServer
from mcp.server.mcpserver.exceptions import ToolError as Refusal

from touchstone.memory import RecallError
from touchstone.records import Call
from touchstone.sandbox import SandboxError
from touchstone.toolbox import Desk, Toolbox, ToolError

NAME = "touchstone"
DESK, CALLS, REPORT = "desk.json", "calls.jsonl", "report.json"


def build(toolbox: Toolbox, names: tuple[str, ...], done: Callable[[], None]) -> MCPServer:
    server = MCPServer(NAME, log_level="ERROR")

    def serve(name: str) -> None:
        method = getattr(toolbox, name)

        # The signature and docstring of the method are what the model is shown.
        @functools.wraps(method)
        def tool(**arguments: object) -> str:
            try:
                answer = toolbox.call(name, **arguments)
            except (ToolError, SandboxError, RecallError) as error:
                # Any other exception reaches the model without its message.
                raise Refusal(str(error)) from None
            done()
            return answer

        server.tool(name=name, structured_output=False)(tool)

    for name in names:
        serve(name)
    return server


def main() -> None:
    directory = Path(sys.argv[1])
    desk = Desk.model_validate_json((directory / DESK).read_text(encoding="utf-8"))

    def log(call: Call) -> None:
        with (directory / CALLS).open("a", encoding="utf-8") as handle:
            handle.write(call.model_dump_json() + "\n")

    toolbox = Toolbox(desk, log)

    def keep() -> None:
        if toolbox.report is not None:
            (directory / REPORT).write_text(toolbox.report.model_dump_json(), encoding="utf-8")

    build(toolbox, desk.permissions.tools(desk.role), keep).run("stdio")


if __name__ == "__main__":
    main()
