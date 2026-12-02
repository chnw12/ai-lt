"""법령 MCP 가 어떤 도구를 갖고 있는지 확인하는 스크립트 (서버에서 실행).
사용: cd /opt/ai-lt/server && set -a && . /etc/ai-lt/env && set +a && .venv/bin/python deploy/mcp_tools.py
선택: 도구 하나 시험  → .venv/bin/python deploy/mcp_tools.py <도구이름> '{"인자":"값"}'
"""
import asyncio
import json
import os
import shlex
import sys

from mcp import ClientSession, StdioServerParameters
from mcp.client.stdio import stdio_client


async def main() -> None:
    cmd = shlex.split(os.getenv("LAW_MCP_COMMAND", "npx -y korean-law-mcp"))
    params = StdioServerParameters(command=cmd[0], args=cmd[1:], env=dict(os.environ))
    async with stdio_client(params) as (read, write):
        async with ClientSession(read, write) as s:
            await s.initialize()
            if len(sys.argv) >= 2:
                args = json.loads(sys.argv[2]) if len(sys.argv) >= 3 else {}
                res = await s.call_tool(sys.argv[1], args)
                for c in res.content:
                    print(getattr(c, "text", c)[:3000])
                return
            tools = await s.list_tools()
            for t in tools.tools:
                print(f"■ {t.name}\n  {(t.description or '').strip()[:200]}")
                print("  인자:", json.dumps(t.inputSchema.get("properties", {}), ensure_ascii=False)[:400])


asyncio.run(main())
