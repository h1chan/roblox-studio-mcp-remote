# Integration test for windows\start-proxy.ps1.
# Runs the real script top-level with Windows networking cmdlets stubbed
# via a throwaway PowerShell profile and a fake mcp-proxy, so argument
# assembly, token handling, port checks and exit codes are actually
# exercised. Unix-only: it needs a shell-script stand-in for mcp-proxy.exe
# and XDG profile discovery. Skipped on Windows; pure logic is covered by
# test-common.ps1 there.
$ErrorActionPreference = 'Stop'

if ($env:OS -eq 'Windows_NT') {
    Write-Host "SKIP: test-start-proxy.ps1 is Unix-only (needs a shell fake for mcp-proxy.exe)"
    exit 0
}

$root = Split-Path -Parent $PSScriptRoot
$windowsDir = Join-Path $root 'windows'
$script:failures = 0

function Check {
    param([string]$Name, [scriptblock]$Test)
    try {
        & $Test
        Write-Host "PASS: $Name"
    } catch {
        $script:failures++
        Write-Host "FAIL: $Name -> $($_.Exception.Message)"
    }
}

$sandbox = Join-Path ([IO.Path]::GetTempPath()) ("rbxstart-" + [guid]::NewGuid().ToString('N'))
$localAppData = Join-Path $sandbox 'localappdata'
$xdgConfig = Join-Path $sandbox 'xdg'
try {
    New-Item -ItemType Directory -Path $sandbox | Out-Null
    New-Item -ItemType Directory -Path $localAppData | Out-Null
    Copy-Item (Join-Path $windowsDir 'start-proxy.ps1') $sandbox
    Copy-Item (Join-Path $windowsDir 'common.ps1') $sandbox

    # Fake %LOCALAPPDATA%\Roblox\mcp.bat.
    $robuxDir = Join-Path $localAppData 'Roblox'
    New-Item -ItemType Directory -Path $robuxDir | Out-Null
    Set-Content -LiteralPath (Join-Path $robuxDir 'mcp.bat') -Value '@echo off'

    # Fake mcp-proxy: prints every argument it receives, prefixed with ARG:.
    $fakeProxy = Join-Path $sandbox '.venv\Scripts\mcp-proxy.exe'
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $fakeProxy) | Out-Null
    Set-Content -LiteralPath $fakeProxy -Value @'
#!/bin/sh
for a in "$@"; do printf 'ARG:%s\n' "$a"; done
'@
    chmod +x $fakeProxy

    # Token with a UTF-8 BOM and trailing newline, exactly what Notepad can produce.
    [IO.File]::WriteAllText((Join-Path $sandbox 'token.txt'),
        [string][char]0xFEFF + "tok123`r`n",
        [System.Text.UTF8Encoding]::new($true))

    # Throwaway profile: stubs for Windows networking cmdlets. RBX_TEST_BUSY=1
    # simulates another program already listening on the port.
    $profileDir = Join-Path $xdgConfig 'powershell'
    New-Item -ItemType Directory -Force -Path $profileDir | Out-Null
    Set-Content -LiteralPath (Join-Path $profileDir 'profile.ps1') -Value @'
function Get-NetRoute {
    param($AddressFamily, $DestinationPrefix, $ErrorAction)
    [pscustomobject]@{ InterfaceIndex = 1; RouteMetric = 10 }
}
function Get-NetIPAddress {
    param($InterfaceIndex, $AddressFamily, $ErrorAction)
    [pscustomobject]@{ IPAddress = '10.20.30.40' }
}
function Get-NetTCPConnection {
    param($LocalPort, $State, $ErrorAction)
    if ($env:RBX_TEST_BUSY -eq '1') { [pscustomobject]@{ LocalPort = $LocalPort } }
}
'@

    $pwsh = (Get-Process -Id $PID).Path
    $scriptPath = Join-Path $sandbox 'start-proxy.ps1'
    $env:LOCALAPPDATA = $localAppData
    $env:XDG_CONFIG_HOME = $xdgConfig

    # --- Normal start ---
    $env:RBX_TEST_BUSY = ''
    $freeOutput = (& $pwsh -File $scriptPath 2>&1 | Out-String)
    $freeExit = $LASTEXITCODE
    $proxyArgs = @($freeOutput -split "`r?`n" | Where-Object { $_ -like 'ARG:*' } | ForEach-Object { $_.Substring(4) })

    Check 'start-proxy exits 0 when everything is ready' {
        if ($freeExit -ne 0) { throw "exit code $freeExit`n$freeOutput" }
    }
    Check 'prints the LAN URL with the resolved port' {
        if ($freeOutput -notmatch 'http://10\.20\.30\.40:8080/mcp/') { throw $freeOutput }
    }
    Check 'reads the token file without the BOM' {
        $idx = [array]::IndexOf($proxyArgs, '--auth-bearer-token')
        if ($idx -lt 0) { throw "no --auth-bearer-token in: $($proxyArgs -join ' ')" }
        if ($proxyArgs[$idx + 1] -ne 'tok123') { throw "token was '$($proxyArgs[$idx + 1])'" }
    }
    Check 'passes the LAN IP as an allowed host, including wildcard port' {
        foreach ($expected in @('10.20.30.40:8080', '10.20.30.40', '10.20.30.40:*', 'localhost:8080')) {
            if ($proxyArgs -notcontains $expected) { throw "missing allowed host $expected" }
        }
    }
    Check 'starts the official server through cmd.exe /s /c' {
        $tail = @($proxyArgs[($proxyArgs.Count - 4)..($proxyArgs.Count - 1)])
        if (($tail -join '|') -ne ('cmd.exe|/s|/c|' + (Join-Path $localAppData 'Roblox\mcp.bat'))) {
            throw ($proxyArgs -join ' ')
        }
    }
    Check 'passes transport, port and log level to the proxy' {
        foreach ($pair in @(@('--transport', 'streamablehttp'), @('--port', '8080'), @('--log-level', 'WARNING'))) {
            $idx = [array]::IndexOf($proxyArgs, $pair[0])
            if ($idx -lt 0 -or $proxyArgs[$idx + 1] -ne $pair[1]) { throw "bad $($pair[0]) in: $($proxyArgs -join ' ')" }
        }
    }

    # --- Port already taken ---
    $env:RBX_TEST_BUSY = '1'
    $busyOutput = (& $pwsh -File $scriptPath 2>&1 | Out-String)
    $busyExit = $LASTEXITCODE
    $env:RBX_TEST_BUSY = ''

    Check 'refuses to start when the port is already in use' {
        if ($busyExit -ne 1) { throw "expected exit 1, got $busyExit`n$busyOutput" }
        if ($busyOutput -notmatch 'already in use') { throw $busyOutput }
        if ($busyOutput -notmatch 'ROBLOX_MCP_PORT') { throw 'no hint about ROBLOX_MCP_PORT' }
        if ($busyOutput -match 'ARG:--host') { throw 'proxy was launched despite busy port' }
    }
} finally {
    Remove-Item $sandbox -Recurse -Force -ErrorAction SilentlyContinue
}

if ($script:failures -gt 0) {
    Write-Host ""
    Write-Host "$($script:failures) test(s) failed"
    exit 1
}
Write-Host ""
Write-Host "All start-proxy integration tests passed"
# Explicit exit: the last native run intentionally exited 1 (busy port),
# and pwsh -File would otherwise leak that as this script's exit code.
exit 0
