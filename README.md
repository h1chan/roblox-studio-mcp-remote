# Roblox Studio MCP Remote

[![CI](https://github.com/h1chan/roblox-studio-mcp-remote/actions/workflows/ci.yml/badge.svg)](https://github.com/h1chan/roblox-studio-mcp-remote/actions/workflows/ci.yml)

Use the **official, built-in Roblox Studio MCP server** from another
machine. Roblox ships its MCP server inside Studio, but it only speaks
stdio on the same Windows machine — so an MCP client running on Linux
(or anywhere else on your network) cannot reach it directly.

This project bridges that gap without touching the official server:
a small proxy on the Windows machine re-exposes the stock
`%LOCALAPPDATA%\Roblox\mcp.bat` stdio server over Streamable HTTP.
Nothing is patched, no custom Studio plugin, no cut-down toolset —
you get the full native tool list (49 tools at the time of writing,
e.g. `execute_luau`, script read/edit/search, playtesting,
screenshots, asset search/insert, Open Cloud invoke).

```
Client machine (e.g. Linux + OpenCode)
   |  MCP over HTTP (Streamable HTTP) + Bearer token
   v
Windows machine: mcp-proxy on :8080        <- transport only, added by this project
   |  stdio (unchanged)
   v
%LOCALAPPDATA%\Roblox\mcp.bat              <- official Roblox server
   |
   v
Roblox Studio (open, with a place loaded)
```

## Requirements

- Windows machine with the latest Roblox Studio and the built-in MCP
  server enabled (steps below). No Python installation required —
  the setup script finds a working system Python or downloads the
  official embeddable package into the `windows\` folder.
- Internet access on the Windows machine for the first run
  (downloads Python embeddable ~10 MB + `mcp-proxy` from PyPI).
- Any MCP client that supports remote Streamable HTTP servers
  (examples below use [OpenCode](https://opencode.ai)).
- Both machines reachable on the same LAN or a VPN (e.g. Tailscale).

## Quick start

### 1. Windows machine (runs Studio)

1. Update Roblox Studio to the latest version.
2. Enable the built-in MCP server:
   **Assistant → … → Manage MCP Servers → Enable Studio as MCP server**.
   Verify `%LOCALAPPDATA%\Roblox\mcp.bat` exists.
3. Copy the `windows\` folder anywhere (e.g. `Downloads\roblox-mcp\`).
   It is self-contained; no other files are needed.
4. Run `windows\start-roblox-mcp-proxy.bat` (one click).
   - Every launch runs `setup.ps1` first. It is idempotent and fast:
     it only installs what is missing (a usable Python ≥ 3.10, or the
     embeddable Python 3.12.10 downloaded from python.org into
     `windows\.python-runtime\`, plus `mcp-proxy`) and recreates
     `windows\token.txt` if it was deleted.
   - Then `start-proxy.ps1` starts `mcp-proxy` on port 8080 with token
     auth, a port-in-use check, and the correct `--allowed-host`
     entries for this machine's LAN IP.
5. If Windows Firewall prompts, allow access on **Private** networks.
6. Leave the window open (Ctrl+C stops the proxy). It prints the URL
   and token, e.g. `http://192.168.1.50:8080/mcp/`.
7. Recommended: give the machine a DHCP reservation so its IP stays stable.

### 2. Client machine (runs your MCP client)

Point your client at `http://<WINDOWS-IP>:8080/mcp/` with header
`Authorization: Bearer <token from token.txt>`.

OpenCode example (`opencode mcp add`):

```sh
opencode mcp add roblox_studio \
  --url http://192.168.1.50:8080/mcp/ \
  --header 'Authorization=Bearer <token>'
```

Or manually in `~/.config/opencode/opencode.json` (see
[`examples/opencode.json`](examples/opencode.json)):

```json
{
  "mcp": {
    "servers": {
      "roblox_studio": {
        "type": "remote",
        "url": "http://192.168.1.50:8080/mcp/",
        "headers": { "Authorization": "Bearer <token>" }
      }
    }
  }
}
```

### 3. Verify

1. Studio is open with a place, the proxy window is running.
2. `opencode mcp list` shows `roblox_studio  connected`.
3. In Studio: Assistant → Manage MCP Servers shows a green indicator
   with the number of connected clients.

## Configuration (Windows side, environment variables)

| Variable | Default | Meaning |
|---|---|---|
| `ROBLOX_MCP_TOKEN` | generated into `token.txt` | Bearer token clients must send |
| `ROBLOX_MCP_HOST` | `0.0.0.0` | Bind address of the proxy |
| `ROBLOX_MCP_PORT` | `8080` | Port of the proxy (invalid values fall back to 8080) |
| `ROBLOX_MCP_LAN_IP` | auto (default-route interface) | IP address printed and trusted in `Host`; set it when auto-detection picks a VPN adapter |
| `ROBLOX_MCP_ALLOWED_HOSTS` | auto (LAN IP + localhost) | Extra comma-separated trusted `Host` authorities |
| `ROBLOX_MCP_LOG_LEVEL` | `WARNING` | `mcp-proxy` log level; use `CRITICAL` to silence the harmless SSE-disconnect traceback |

Example: run on a different port and pin the advertised address:

```bat
set ROBLOX_MCP_PORT=8090
set ROBLOX_MCP_LAN_IP=192.168.1.50
start-roblox-mcp-proxy.bat
```

Rotate the token: stop the proxy, delete `windows\token.txt`,
run `setup.ps1`, update the client with the new token.

## Security

- The token is mandatory: anyone who can reach port 8080 **with** the
  token can execute Luau in your open place. Treat it like a password.
- Keep the proxy on a home LAN or a private VPN (Tailscale/WireGuard).
  Do not expose it to the public internet without an HTTPS reverse proxy.
- Only allow the Windows Firewall prompt for **Private** networks.
- Open Cloud permissions are still enforced per game inside Studio
  (MCP Permissions) — this bridge does not bypass them.

## Troubleshooting

- **`mcp.bat not found`** — the built-in MCP server is not enabled in
  Studio (step 1.2) or Studio is outdated.
- **Client cannot connect / 401** — proxy not running, wrong IP, or wrong
  token. From the client machine, `POST http://<IP>:8080/mcp/` without a
  token returning HTTP 401 means the proxy is alive and waiting for auth.
- **HTTP 421 "Invalid Host header"** — the proxy was started by an old
  `start-proxy.ps1` without `--allowed-host` entries. Update the script
  and restart, or set `ROBLOX_MCP_ALLOWED_HOSTS=<IP>:8080,<IP>`.
- **`ClosedResourceError` traceback in the proxy window** — harmless
  noise when a client closes its SSE stream. The proxy keeps running;
  set `ROBLOX_MCP_LOG_LEVEL=CRITICAL` to hide it.
- **`port 8080 is already in use`** — another program listens on the
  port. Stop it or run with `set ROBLOX_MCP_PORT=8090` (and use the new
  port in the client URL too).
- **Printed URL shows a VPN/virtual adapter address** — set
  `ROBLOX_MCP_LAN_IP=<real LAN IP>` before launching.
- **Token was edited in Notepad** — a UTF-8 BOM or trailing spaces are
  stripped automatically, but the token itself must match exactly.
- **Connected but no tools / nothing works** — restart the proxy while
  Studio is open with a place, then restart the MCP client session.
- **Python download failed** — no internet or python.org unreachable.
  Install Python manually from python.org ("Add python.exe to PATH")
  and run the launcher again; it will prefer the system Python.
- **Stops working after a reboot** — the machine likely got a new DHCP
  IP. Update the client URL, or set a DHCP reservation (step 1.7).

## Limitations

- One proxy process fronts one stdio backend: effectively one Studio
  instance / one active client session at a time.
- Plain HTTP only (no TLS built in) — rely on LAN/VPN isolation.
- The launcher scripts target Windows, because the official server is
  Windows-only there; the underlying `mcp-proxy` approach is portable.

## Development

`windows\` contains three PowerShell scripts split by responsibility:
`setup.ps1` (idempotent install, safe to re-run on every launch),
`start-proxy.ps1` (starts the proxy) and `common.ps1` (shared helpers:
token, port, host allow-list, LAN IP, port check). The
`start-roblox-mcp-proxy.bat` one-click entry point runs setup, then start.

Tests:

- `tests/smoke_test.py` — spawns `mcp-proxy` in front of a dummy stdio
  MCP server and verifies 401 without token, then initialize →
  tools/list → tools/call over Streamable HTTP with auth.
- `tests/test-common.ps1` — unit tests for `common.ps1` (BOM stripping,
  token creation, port validation, host allow-list, IPv4 filtering).
- `tests/test-start-proxy.ps1` — runs the real `start-proxy.ps1` with
  stubbed Windows cmdlets and a fake proxy to check argument assembly,
  token handling, and the port-in-use refusal (Unix-only, skipped on
  Windows).
- `tests/check-ps-syntax.ps1` — parses every `.ps1` under `windows\`.

CI (`.github/workflows/ci.yml`) runs the syntax check and unit tests on
`windows-latest`, and the smoke test plus both PowerShell test suites on
Ubuntu. Run locally with `pwsh -NoProfile -File tests/test-common.ps1`,
`pwsh -NoProfile -File tests/test-start-proxy.ps1`, and
`python tests/smoke_test.py`.

## Links

- Official docs: <https://create.roblox.com/docs/studio/mcp>
- Proxy: <https://github.com/sparfenyuk/mcp-proxy>
- Older standalone server (deprecated by Roblox): <https://github.com/Roblox/studio-rust-mcp-server>

## License

MIT — see [LICENSE](LICENSE).
