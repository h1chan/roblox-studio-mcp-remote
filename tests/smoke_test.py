"""Smoke test: mcp-proxy in front of a dummy stdio MCP server.

Spawns the proxy exactly like windows/start-proxy.ps1 does
(Streamable HTTP + bearer token + allowed host), then verifies
initialize -> tools/list -> tools/call through a real MCP client.

Requires: pip install 'mcp-proxy==0.15.2' 'mcp==1.30.0'
Run:      python tests/smoke_test.py
"""

import asyncio
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

from mcp import ClientSession
from mcp.client.streamable_http import streamablehttp_client

PORT = 18080
TOKEN = "smoke-test-token"
URL = f"http://127.0.0.1:{PORT}/mcp/"

DUMMY_SERVER = '''
from mcp.server.fastmcp import FastMCP

mcp = FastMCP("dummy-studio")


@mcp.tool()
def ping(message: str) -> str:
    """Echo back the message."""
    return f"pong: {message}"


if __name__ == "__main__":
    mcp.run(transport="stdio")
'''


async def check() -> None:
    headers = {"Authorization": f"Bearer {TOKEN}"}
    async with streamablehttp_client(URL, headers=headers) as (read, write, _):
        async with ClientSession(read, write) as session:
            info = await session.initialize()
            assert info.serverInfo.name == "dummy-studio", info.serverInfo
            tools = await session.list_tools()
            names = [t.name for t in tools.tools]
            assert names == ["ping"], names
            result = await session.call_tool("ping", {"message": "hi"})
            assert result.content[0].text == "pong: hi", result.content
    print("SMOKE TEST OK: initialize, tools/list and tools/call over HTTP+auth work")


async def check_with_retry() -> None:
    deadline = time.time() + 30
    last_exc: Exception | None = None
    while time.time() < deadline:
        try:
            await check()
            return
        except Exception as exc:  # proxy still starting up
            last_exc = exc
            await asyncio.sleep(0.5)
    raise AssertionError(f"proxy never became ready: {last_exc}")


def main() -> None:
    proxy_exe = shutil.which("mcp-proxy") or str(Path(sys.executable).with_name("mcp-proxy"))
    if not Path(proxy_exe).exists():
        sys.exit(f"mcp-proxy not found (looked for {proxy_exe}); pip install mcp-proxy")

    with tempfile.TemporaryDirectory() as tmp:
        dummy = Path(tmp) / "dummy_server.py"
        dummy.write_text(DUMMY_SERVER, encoding="utf-8")
        proc = subprocess.Popen(
            [
                proxy_exe,
                "--host", "127.0.0.1",
                "--port", str(PORT),
                "--transport", "streamablehttp",
                "--auth-bearer-token", TOKEN,
                "--allowed-host", f"127.0.0.1:{PORT}",
                "--allowed-host", "127.0.0.1",
                "--log-level", "WARNING",
                "--", sys.executable, str(dummy),
            ],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        try:
            asyncio.run(check_with_retry())
        finally:
            proc.terminate()
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                proc.kill()


if __name__ == "__main__":
    main()
