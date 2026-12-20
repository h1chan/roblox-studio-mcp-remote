# Start the proxy only. Installation lives in setup.ps1.
$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $root 'common.ps1')

$BindHost = if ($env:ROBLOX_MCP_HOST) { $env:ROBLOX_MCP_HOST } else { '0.0.0.0' }
$Port     = Resolve-Port -Value $env:ROBLOX_MCP_PORT -Default 8080
$LogLevel = if ($env:ROBLOX_MCP_LOG_LEVEL) { $env:ROBLOX_MCP_LOG_LEVEL } else { 'WARNING' }
$mcpBat   = Join-Path $env:LOCALAPPDATA 'Roblox\mcp.bat'

if (-not (Test-Path $mcpBat)) {
    Write-Host "ERROR: $mcpBat not found. Enable the Studio MCP server first (see README)."
    exit 1
}

$proxyExe = $null
foreach ($candidate in @(
    (Join-Path $root '.venv\Scripts\mcp-proxy.exe'),
    (Join-Path $root '.python-runtime\Scripts\mcp-proxy.exe'))) {
    if (Test-Path $candidate) { $proxyExe = $candidate; break }
}
if (-not $proxyExe) {
    Write-Host "ERROR: mcp-proxy is not installed. Run setup.ps1 first."
    exit 1
}

$token = Resolve-Token -Root $root -EnvToken $env:ROBLOX_MCP_TOKEN
if (-not $token) {
    Write-Host "ERROR: no token found. Run setup.ps1 first (or set ROBLOX_MCP_TOKEN)."
    exit 1
}

if (-not (Test-PortAvailable $Port)) {
    Write-Host "ERROR: port $Port is already in use on this machine."
    Write-Host "Stop the other program, or pick another port, e.g.:"
    Write-Host "  set ROBLOX_MCP_PORT=8090"
    Write-Host "  start-roblox-mcp-proxy.bat"
    Write-Host "(then use the new port in your client URL too)"
    exit 1
}

$lanIp = Get-LanIPv4 -Preferred $env:ROBLOX_MCP_LAN_IP
$allowedHosts = Resolve-HostAllowList -Port $Port -LanIp $lanIp -ExtraHosts $env:ROBLOX_MCP_ALLOWED_HOSTS

Write-Host ""
Write-Host "Roblox Studio MCP proxy is starting..."
if ($lanIp) {
    Write-Host "  URL:   http://$lanIp`:$Port/mcp/"
} else {
    Write-Host "  URL:   http://<THIS-MACHINE-IP>:$Port/mcp/  (no LAN IPv4 found - are you offline?)"
    Write-Host "         Set ROBLOX_MCP_LAN_IP to force the address to advertise."
}
Write-Host "  Token: $token"
Write-Host "Copy the token into your MCP client config (Authorization: Bearer <token>)."
Write-Host "Keep this window open. Press Ctrl+C to stop."
if (Test-LoopbackBind $BindHost) {
    Write-Host ""
    Write-Host "WARNING: ROBLOX_MCP_HOST=$BindHost only accepts local connections;"
    Write-Host "         remote clients will not reach this proxy."
}
Write-Host ""

$proxyArgs = @('--host', $BindHost, '--port', $Port, '--transport', 'streamablehttp',
               '--initialization-timeout', '60', '--auth-bearer-token', $token,
               '--log-level', $LogLevel)
foreach ($h in $allowedHosts) { $proxyArgs += '--allowed-host'; $proxyArgs += $h }
# /s keeps quoted paths (e.g. a profile path with spaces) intact.
$proxyArgs += @('--', 'cmd.exe', '/s', '/c', $mcpBat)

& $proxyExe @proxyArgs
