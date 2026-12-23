# One-time setup: find or download Python, install mcp-proxy, create token.
# Safe to re-run: existing installs are reused and nothing is re-downloaded.
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$root = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $root 'common.ps1')

# Package spec is embedded so the windows\ folder works standalone,
# wherever it is copied - no external requirements.txt needed.
$mcpProxySpec = 'mcp-proxy==0.15.2'
$pyVersion    = '3.12.10'
$mcpBat       = Join-Path $env:LOCALAPPDATA 'Roblox\mcp.bat'
$runtime      = Join-Path $root '.python-runtime'
$venvDir      = Join-Path $root '.venv'
$venvPython   = Join-Path $venvDir 'Scripts\python.exe'
$embedPython  = Join-Path $runtime 'python.exe'
$venvProxy    = Join-Path $venvDir 'Scripts\mcp-proxy.exe'
$embedProxy   = Join-Path $runtime 'Scripts\mcp-proxy.exe'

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

function Install-PythonPackage {
    param([string]$PythonExe, [string]$Spec)
    # See Test-PipAvailable: keep native stderr from becoming a terminating error.
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & $PythonExe -m pip install -q --no-warn-script-location $Spec
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $previous
    }
    if ($code -ne 0) { throw "pip install failed (exit $code)" }
}

function Install-Pip {
    param([string]$PythonExe, [string]$RuntimeDir)
    if (Test-PipAvailable $PythonExe) { return }
    if ($RuntimeDir) { Enable-EmbeddedSite -RuntimeDir $RuntimeDir }
    $getPip = Join-Path $env:TEMP 'get-pip.py'
    Write-Host "pip is missing - bootstrapping it..."
    Invoke-WebRequest -Uri 'https://bootstrap.pypa.io/get-pip.py' -OutFile $getPip -UseBasicParsing
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & $PythonExe $getPip --no-warn-script-location
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $previous
    }
    Remove-Item $getPip -Force -ErrorAction SilentlyContinue
    if ($code -ne 0) { throw "get-pip failed (exit $code)" }
    if (-not (Test-PipAvailable $PythonExe)) {
        throw "pip was bootstrapped but is still not importable; delete .python-runtime and retry"
    }
}

function Install-ToVenv {
    param([string]$Exe, [string[]]$PrefixArgs = @())
    Write-Host "System Python found - creating venv in .venv\ ..."
    & $Exe @PrefixArgs -m venv $venvDir
    if ($LASTEXITCODE -ne 0 -and (Test-Path $venvDir)) {
        # A half-created venv from an interrupted run blocks every retry.
        Write-Host "Existing .venv is broken - recreating it..."
        Remove-Item $venvDir -Recurse -Force -ErrorAction SilentlyContinue
        & $Exe @PrefixArgs -m venv $venvDir
    }
    if ($LASTEXITCODE -ne 0) { throw "venv creation failed" }
    Install-PythonPackage -PythonExe $venvPython -Spec $mcpProxySpec
}

function Install-EmbeddedPython {
    $url    = "https://www.python.org/ftp/python/$pyVersion/python-$pyVersion-embed-amd64.zip"
    $zip    = Join-Path $env:TEMP "python-$pyVersion-embed-amd64.zip"

    Write-Host "No usable Python found - downloading embeddable Python $pyVersion from python.org..."
    Invoke-WebRequest -Uri $url -OutFile $zip -UseBasicParsing
    if (Test-Path $runtime) { Remove-Item $runtime -Recurse -Force }
    Expand-Archive $zip -DestinationPath $runtime -Force

    Enable-EmbeddedSite -RuntimeDir $runtime
    Install-Pip -PythonExe $embedPython -RuntimeDir $runtime
    Write-Host "Installing mcp-proxy..."
    Install-PythonPackage -PythonExe $embedPython -Spec $mcpProxySpec

    Remove-Item $zip -Force -ErrorAction SilentlyContinue
}

try {
    if ((Test-Path $venvProxy) -or (Test-Path $embedProxy)) {
        Write-Host "mcp-proxy already installed - skipping download."
    } elseif (Test-Path $embedPython) {
        # Embedded Python from a previous (possibly interrupted) run: reuse it.
        Write-Host "Reusing existing embedded Python - installing mcp-proxy..."
        Install-Pip -PythonExe $embedPython -RuntimeDir $runtime
        Write-Host "Installing mcp-proxy..."
        Install-PythonPackage -PythonExe $embedPython -Spec $mcpProxySpec
    } elseif (Test-UsablePython 'py' @('-3')) {
        Install-ToVenv 'py' @('-3')
    } elseif (Test-UsablePython 'python') {
        Install-ToVenv 'python'
    } else {
        Install-EmbeddedPython
    }
} catch {
    Write-Host ""
    Write-Host "Setup failed: $($_.Exception.Message)"
    Write-Host "Fix suggestions:"
    Write-Host "  - check the internet connection and retry"
    Write-Host "  - or install Python 3.10+ from https://www.python.org/downloads/"
    Write-Host "    ('Add python.exe to PATH'), then run this script again"
    Write-Host "  - if .venv or .python-runtime is half-installed, delete it and retry"
    exit 1
}

$token = Resolve-Token -Root $root -EnvToken $env:ROBLOX_MCP_TOKEN -CreateIfMissing

Write-Host ""
Write-Host "Setup complete. Token: $token"
Write-Host "Next: run start-roblox-mcp-proxy.bat to start the proxy."
