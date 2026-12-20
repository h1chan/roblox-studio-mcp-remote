"""Smoke test: mcp-proxy in front of a dummy stdio MCP server.

Spawns the proxy the same way windows/start-proxy.ps1 does
(Streamable HTTP + bearer token + allowed hosts), then verifies:
  * requests without a token are rejected with 401
  * initialize -> tools/list -> tools/call works with the token

Requires: pip install 'mcp-proxy==0.15.2' 'mcp==1.30.0'
Run:      python tests/smoke_test.py
"""

import asyncio
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
from pathlib import Path

TOKEN = "smoke-test-token"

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


def free_port() -> int:
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def assert_unauthorized(url: str) -> None:
    request = urllib.request.Request(
        url,
        data=b'{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}',
        headers={
            "Content-Type": "application/json",
            "Accept": "application/json, text/event-stream",
        },
        method="POST",
    )
    try:
        with urllib.request.urlopen(request, timeout=10) as response:
            raise AssertionError(f"expected 401 without token, got {response.status}")
    except urllib.error.HTTPError as exc:
        assert exc.code == 401, f"expected 401 without token, got {exc.code}"
    print("UNAUTHORIZED CHECK OK: request without token gets 401")


async def check_tools(url: str) -> None:
    from mcp import ClientSession
    from mcp.client.streamable_http import streamablehttp_client

    headers = {"Authorization": f"Bearer {TOKEN}"}
    async with streamablehttp_client(url, headers=headers) as (read, write, _):
        async with ClientSession(read, write) as session:
            info = await session.initialize()
            assert info.serverInfo.name == "dummy-studio", info.serverInfo
            tools = await session.list_tools()
            names = [tool.name for tool in tools.tools]
            assert names == ["ping"], names
            result = await session.call_tool("ping", {"message": "hi"})
            assert result.content[0].text == "pong: hi", result.content


async def check_tools_with_retry(url: str) -> None:
    deadline = time.time() + 30
    last_error: Exception | None = None
    while time.time() < deadline:
        try:
            await check_tools(url)
            return
        except Exception as exc:  # proxy still starting up
            last_error = exc
            await asyncio.sleep(0.5)
    raise AssertionError(f"proxy never became ready: {last_error}")


def main() -> None:
    proxy_exe = shutil.which("mcp-proxy")
    if not proxy_exe:
        candidate = Path(sys.executable).with_name("mcp-proxy.exe" if sys.platform == "win32" else "mcp-proxy")
        proxy_exe = str(candidate) if candidate.exists() else None
    if not proxy_exe:
        sys.exit("mcp-proxy not found on PATH; pip install 'mcp-proxy==0.15.2'")

    port = free_port()
    url = f"http://127.0.0.1:{port}/mcp/"

    with tempfile.TemporaryDirectory() as tmp:
        dummy = Path(tmp) / "dummy_server.py"
        dummy.write_text(DUMMY_SERVER, encoding="utf-8")
        proc = subprocess.Popen(
            [
                proxy_exe,
                "--host", "127.0.0.1",
                "--port", str(port),
                "--transport", "streamablehttp",
                "--auth-bearer-token", TOKEN,
                "--allowed-host", f"127.0.0.1:{port}",
                "--allowed-host", "127.0.0.1",
                "--log-level", "WARNING",
                "--", sys.executable, str(dummy),
            ],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        try:
            asyncio.run(check_tools_with_retry(url))
            assert_unauthorized(url)
            print("SMOKE TEST OK: auth, initialize, tools/list and tools/call work")
        finally:
            proc.terminate()
            try:
                proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                proc.kill()


if __name__ == "__main__":
    main()
