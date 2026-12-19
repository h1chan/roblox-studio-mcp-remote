# One-time setup: find or download Python, install mcp-proxy, create token.
# Safe to re-run: existing installs are reused.
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$root         = Split-Path -Parent $MyInvocation.MyCommand.Path
# Package spec is embedded so the windows\ folder works standalone,
# wherever it is copied - no external requirements.txt needed.
$mcpProxySpec = 'mcp-proxy==0.15.2'
$mcpBat       = Join-Path $env:LOCALAPPDATA 'Roblox\mcp.bat'

if (-not (Test-Path $mcpBat)) {
    Write-Host "ERROR: $mcpBat not found."
    Write-Host "Open Roblox Studio -> Assistant -> ... -> Manage MCP Servers"
    Write-Host "and turn on 'Enable Studio as MCP server' first."
    exit 1
}

function Test-UsablePython {
    param([string]$Exe, [string[]]$PrefixArgs = @())
    try {
        $v = & $Exe @PrefixArgs --version 2>&1
        if ($LASTEXITCODE -ne 0) { return $false }
        if ("$v" -notmatch 'Python (\d+)\.(\d+)') { return $false }
        $major = [int]$Matches[1]; $minor = [int]$Matches[2]
        if ($major -ne 3 -or $minor -lt 10) { return $false }
        & $Exe @PrefixArgs -m pip --version *> $null
        return ($LASTEXITCODE -eq 0)
    } catch { return $false }
}

function Install-ToVenv {
    param([string]$Exe, [string[]]$PrefixArgs = @())
    Write-Host "System Python found - creating venv in .venv\ ..."
    & $Exe @PrefixArgs -m venv (Join-Path $root '.venv')
    if ($LASTEXITCODE -ne 0) { throw "venv creation failed" }
    & (Join-Path $root '.venv\Scripts\python.exe') -m pip install -q $mcpProxySpec
    if ($LASTEXITCODE -ne 0) { throw "pip install failed" }
}

function Install-EmbeddedPython {
    $pyVer   = '3.12.10'
    $url     = "https://www.python.org/ftp/python/$pyVer/python-$pyVer-embed-amd64.zip"
    $runtime = Join-Path $root '.python-runtime'
    $zip     = Join-Path $env:TEMP "python-$pyVer-embed-amd64.zip"
    $getPip  = Join-Path $env:TEMP 'get-pip.py'

    Write-Host "No usable Python found - downloading embeddable Python $pyVer from python.org..."
    Invoke-WebRequest -Uri $url -OutFile $zip -UseBasicParsing
    if (Test-Path $runtime) { Remove-Item $runtime -Recurse -Force }
    Expand-Archive $zip -DestinationPath $runtime -Force

    # Embeddable builds ship with site-packages disabled; enable it.
    $pthPath = (Get-ChildItem $runtime -Filter 'python*._pth' | Select-Object -First 1).FullName
    $pth = Get-Content $pthPath
    $pth = $pth -replace '^#import site', 'import site'
    if ($pth -notcontains 'Lib\site-packages') { $pth += 'Lib\site-packages' }
    Set-Content -Path $pthPath -Value $pth -Encoding ASCII

    $pyExe = Join-Path $runtime 'python.exe'
    Write-Host "Bootstrapping pip..."
    Invoke-WebRequest -Uri 'https://bootstrap.pypa.io/get-pip.py' -OutFile $getPip -UseBasicParsing
    & $pyExe $getPip --no-warn-script-location
    if ($LASTEXITCODE -ne 0) { throw "get-pip failed" }
    Write-Host "Installing mcp-proxy..."
    & $pyExe -m pip install -q --no-warn-script-location $mcpProxySpec
    if ($LASTEXITCODE -ne 0) { throw "pip install failed" }
}

$venvProxy  = Join-Path $root '.venv\Scripts\mcp-proxy.exe'
$embedProxy = Join-Path $root '.python-runtime\Scripts\mcp-proxy.exe'

$embedPython = Join-Path $root '.python-runtime\python.exe'

if ((Test-Path $venvProxy) -or (Test-Path $embedProxy)) {
    Write-Host "mcp-proxy already installed - skipping."
} elseif (Test-Path $embedPython) {
    # Embedded Python was downloaded by a previous (partial) run: reuse it.
    Write-Host "Reusing existing embedded Python - installing mcp-proxy..."
    & $embedPython -m pip install -q --no-warn-script-location $mcpProxySpec
    if ($LASTEXITCODE -ne 0) { throw "pip install failed" }
} elseif (Test-UsablePython 'py' @('-3')) {
    Install-ToVenv 'py' @('-3')
} elseif (Test-UsablePython 'python') {
    Install-ToVenv 'python'
} else {
    Install-EmbeddedPython
}

# Token: env ROBLOX_MCP_TOKEN, else existing token.txt, else generate.
$token = $env:ROBLOX_MCP_TOKEN
$tokenFile = Join-Path $root 'token.txt'
if (-not $token -and (Test-Path $tokenFile)) { $token = (Get-Content $tokenFile -Raw).Trim() }
if (-not $token) {
    $token = [guid]::NewGuid().ToString('N')
    Set-Content -Path $tokenFile -Value $token -Encoding ASCII
}

Write-Host ""
Write-Host "Setup complete. Token: $token"
Write-Host "Next: run start-roblox-mcp-proxy.bat (it runs setup only when needed, then starts the proxy)."
