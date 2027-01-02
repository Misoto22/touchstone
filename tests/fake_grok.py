#!/usr/bin/env python
"""Stands in for the `grok` program: same arguments, same events, real MCP client."""

import asyncio
import json
import os
import sys
import tomllib
from pathlib import Path

from mcp import ClientSession, StdioServerParameters
from mcp.client.stdio import stdio_client

PLAN = json.loads((Path(__file__).parent / "plan.json").read_text())
SIGNED_OUT = "Not signed in. To authenticate without a browser, run:\n  grok login --device-code"
COUNTS = {"inputTokens": 40, "cacheReadInputTokens": 60, "outputTokens": 5}
MODELS = [
    {"modelId": "grok-4.7", "name": "Grok 4.7", "_meta": {"reasoningEfforts": PLAN.get("efforts")}},
    {"modelId": "grok-4.5", "name": "Grok 4.5"},
]


def say(**event: object) -> None:
    print(json.dumps(event), flush=True)


def use(name: str, given: dict[str, object]) -> None:
    block = {"type": "tool_use", "id": "1", "name": name, "input": given}
    say(type="assistant", message={"content": [block]})


def init(**given: object) -> None:
    say(type="system", subtype="init", **given)


async def main() -> None:
    told = Path(".grok/config.toml").read_text()
    seen = {"env": dict(os.environ), "argv": sys.argv[1:], "stdin": sys.stdin.read()}
    Path(PLAN["seen"]).write_text(json.dumps(seen | {"settings": tomllib.loads(told)}))
    if PLAN.get("signed_out"):
        init(session_id="", apiKeySource="user", model="unknown", tools=[])
        say(type="result", subtype="error_during_execution", is_error=True, errors=[SIGNED_OUT])
        sys.exit(1)
    kept = tomllib.loads(told)["mcp_servers"]["touchstone"]
    parameters = StdioServerParameters(command=kept["command"], args=kept["args"], env=kept["env"])
    async with stdio_client(parameters) as streams, ClientSession(*streams) as client:
        await client.initialize()
        tools = PLAN.get("tools", ["search_tool", "use_tool"])
        source = PLAN.get("source", "oauth")
        init(session_id="s", apiKeySource=source, model="grok-4.7", tools=tools)
        use("search_tool", {"query": "touchstone"})
        for name, given in PLAN.get("others", ()):
            use(name, given)
        for name, arguments in PLAN.get("calls", ()):
            use("use_tool", {"tool_name": f"touchstone__{name}", "tool_input": arguments})
            await client.call_tool(name, arguments)
    usage = {"input_tokens": 40, "cache_read_input_tokens": 60, "output_tokens": 5}
    result = {"subtype": "success", "is_error": False, "stop_reason": "end_turn", "usage": usage}
    result |= {"total_cost_usd": 0.0, "modelUsage": {"grok-4.7": COUNTS}}
    say(type="result", **result | PLAN.get("result", {}))


if sys.argv[1:3] == ["usage", "--json"]:
    if PLAN.get("signed_out"):
        sys.exit(f"Error: {SIGNED_OUT}")
    print(json.dumps(PLAN.get("grok", {"status": "noBillingData"}), indent=2))
elif sys.argv[1:3] == ["sessions", "delete"]:
    Path(PLAN["seen"]).with_suffix(".deleted").write_text(sys.argv[3])
elif sys.argv[-2:] == ["agent", "stdio"]:
    asked = json.loads(sys.stdin.readline())
    say(id=asked["id"], result={"_meta": {"modelState": {"availableModels": MODELS}}})
else:
    asyncio.run(main())
