#!/usr/bin/env python
"""Stands in for the `agy` program: same arguments, same events, real MCP client."""

import asyncio
import json
import os
import sys
from pathlib import Path

from mcp import ClientSession, StdioServerParameters
from mcp.client.stdio import stdio_client

PLAN = json.loads((Path(__file__).parent / "plan.json").read_text())


def say(event: str, **rest: object) -> None:
    print(json.dumps({"event": event, **rest}), flush=True)


def tool(name: str, state: str, **given: object) -> None:
    step = {"step_type": "tool", "tool_name": name, "state": state}
    say("step_update", step_update=step | {"tool_info": {"parameters": given}})


async def main() -> None:
    option = {name: sys.argv[sys.argv.index(name) + 1] for name in ("--settings", "--print")}
    Path(PLAN["seen"]).write_text(json.dumps({"env": dict(os.environ), "option": option}))
    say("init", init={"model": "gemini-4-neon-high"})
    kept = json.loads(Path(".agents/mcp_config.json").read_text())["mcpServers"]["touchstone"]
    parameters = StdioServerParameters(
        command=kept["command"], args=kept["args"], env=dict(os.environ)
    )
    async with stdio_client(parameters) as streams, ClientSession(*streams) as client:
        await client.initialize()
        for name, state in PLAN.get("others", ()):
            tool(name, state)
        for name, arguments in PLAN.get("calls", ()):
            tool("call_mcp_tool", "ACTIVE", ServerName="touchstone", ToolName=name)
            await client.call_tool(name, arguments)
    usage = {"input_tokens": 40, "cache_read_tokens": 60, "output_tokens": 5}
    say("result", result={"status": "SUCCESS", "usage": usage})


if sys.argv[1] == "usage":
    print(json.dumps({"command": {"data": PLAN["usage"]}}))
elif sys.argv[1] == "models":
    print(PLAN["models"])
else:
    asyncio.run(main())
