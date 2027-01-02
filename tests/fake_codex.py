#!/usr/bin/env python
"""Stands in for the `codex` program: same arguments, same events, real MCP client."""

import asyncio
import json
import os
import sys
import tomllib
from pathlib import Path

from mcp import ClientSession, StdioServerParameters
from mcp.client.stdio import stdio_client

PLAN = json.loads((Path(__file__).parent / "plan.json").read_text())


def say(**event: object) -> None:
    print(json.dumps(event), flush=True)


def serve() -> None:
    """`codex app-server`, which answers while its input is open."""
    for line in sys.stdin:
        asked = json.loads(line)
        if "id" in asked:
            say(id=asked["id"], result=PLAN["answers"].get(asked["method"], {}))


async def main() -> None:
    given = [sys.argv[at + 1] for at, each in enumerate(sys.argv) if each == "-c"]
    settings = tomllib.loads("\n".join(given))
    Path(PLAN["seen"]).write_text(
        json.dumps({"env": dict(os.environ), "settings": settings, "stdin": sys.stdin.read()})
    )
    server = settings["mcp_servers"]["touchstone"]
    parameters = StdioServerParameters(
        command=server["command"], args=server["args"], env=server["env"]
    )
    async with stdio_client(parameters) as streams, ClientSession(*streams) as client:
        await client.initialize()
        for tool, arguments in PLAN.get("calls", ()):
            say(type="item.started", item={"type": "mcp_tool_call", "server": "touchstone"})
            await client.call_tool(tool, arguments)
        for item in PLAN.get("items", ()):
            say(type="item.started", item=item)
    usage = {"input_tokens": 100, "cached_input_tokens": 60, "output_tokens": 5}
    say(type="turn.completed", usage=usage)


if sys.argv[1] == "app-server":
    serve()
else:
    asyncio.run(main())
