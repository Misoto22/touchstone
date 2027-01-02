#!/usr/bin/env python
"""Stands in for the `claude` program: same arguments, same events, real MCP client.

`FAKE_CLAUDE` in its own script decides what it does; see `test_engine.py`.
"""

import asyncio
import json
import os
import sys
from pathlib import Path

from mcp import ClientSession, StdioServerParameters
from mcp.client.stdio import stdio_client


def say(**event: object) -> None:
    print(json.dumps(event), flush=True)


async def main() -> None:
    plan = json.loads((Path(__file__).parent / "plan.json").read_text())
    option = {name: sys.argv[sys.argv.index(name) + 1] for name in plan.get("options", ())}
    Path(plan["seen"]).write_text(
        json.dumps({"env": dict(os.environ), "option": option, "stdin": sys.stdin.read()})
    )
    servers = json.loads(sys.argv[sys.argv.index("--mcp-config") + 1])["mcpServers"]
    [(name, server)] = servers.items()
    parameters = StdioServerParameters(
        command=server["command"], args=server["args"], env=dict(os.environ)
    )
    async with stdio_client(parameters) as streams, ClientSession(*streams) as client:
        await client.initialize()
        tools = [f"mcp__{name}__{tool.name}" for tool in (await client.list_tools()).tools]
        say(
            type="system",
            subtype="init",
            model="fake-1",
            tools=tools + plan.get("more_tools", []),
            apiKeySource=plan.get("source", "none"),
        )
        for event in plan.get("events", ()):
            say(**event)
        for tool, arguments in plan.get("calls", ()):
            answer = await client.call_tool(tool, arguments)
            say(type="user", text=answer.content[0].text)
            with Path(plan["seen"]).with_suffix(".answers").open("a") as handle:
                handle.write(json.dumps(answer.content[0].text) + "\n")
    say(
        type="result",
        **{"subtype": "success", "is_error": False, "total_cost_usd": 0.25}
        | {"usage": {"input_tokens": 3, "cache_read_input_tokens": 4, "output_tokens": 5}}
        | plan.get("result", {}),
    )


asyncio.run(main())
