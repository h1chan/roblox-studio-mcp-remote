# Start the proxy only. Installation lives in setup.ps1.
$ErrorActionPreference = 'Stop'

$root    = Split-Path -Parent $MyInvocation.MyCommand.Path
$BindHost = if ($env:ROBLOX_MCP_HOST) { $env:ROBLOX_MCP_HOST } else { '0.0.0.0' }
$Port    = if ($env:ROBLOX_MCP_PORT) { $env:ROBLOX_MCP_PORT } else { '8080' }
$mcpBat  = Join-Path $env:LOCALAPPDATA 'Roblox\mcp.bat'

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

$token = $env:ROBLOX_MCP_TOKEN
$tokenFile = Join-Path $root 'token.txt'
if (-not $token -and (Test-Path $tokenFile)) { $token = (Get-Content $tokenFile -Raw).Trim() }
if (-not $token) {
    Write-Host "ERROR: no token found. Run setup.ps1 first (or set ROBLOX_MCP_TOKEN)."
    exit 1
}

# Prefer the IPv4 address of the default-route interface (avoids picking
# a VPN/virtual adapter on multi-homed machines); fall back to any LAN IP.
$localIp = $null
try {
    $route = Get-NetRoute -AddressFamily IPv4 -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue |
        Sort-Object RouteMetric | Select-Object -First 1
    if ($route) {
        $localIp = (Get-NetIPAddress -InterfaceIndex $route.InterfaceIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue |
            Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254*' } |
            Select-Object -First 1).IPAddress
    }
} catch { }
if (-not $localIp) {
    $localIp = (Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object { $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254*' } |
        Select-Object -First 1).IPAddress
}

Write-Host ""
Write-Host "Roblox Studio MCP proxy is starting..."
Write-Host "  URL:   http://$localIp`:$Port/mcp/"
Write-Host "  Token: $token"
Write-Host "Copy the token into the Linux OpenCode config (Authorization: Bearer <token>)."
Write-Host "Keep this window open. Press Ctrl+C to stop."
Write-Host ""

# The MCP SDK rejects requests whose Host header is not in an allow-list
# (421 Invalid Host header). Trust localhost plus this machine's LAN IP,
# plus any extra hosts from ROBLOX_MCP_ALLOWED_HOSTS (comma-separated).
$allowedHosts = @("localhost:$Port", 'localhost', "127.0.0.1:$Port", '127.0.0.1')
if ($localIp) { $allowedHosts += "$localIp`:$Port"; $allowedHosts += $localIp; $allowedHosts += "$localIp`:*" }
if ($env:ROBLOX_MCP_ALLOWED_HOSTS) { $allowedHosts += $env:ROBLOX_MCP_ALLOWED_HOSTS -split ',' }

$proxyArgs = @('--host', $BindHost, '--port', $Port, '--transport', 'streamablehttp',
               '--initialization-timeout', '60', '--auth-bearer-token', $token)
foreach ($h in $allowedHosts) { $proxyArgs += '--allowed-host'; $proxyArgs += $h }
# /s keeps quoted paths (e.g. a profile path with spaces) intact.
$proxyArgs += @('--', 'cmd.exe', '/s', '/c', $mcpBat)

& $proxyExe @proxyArgs
