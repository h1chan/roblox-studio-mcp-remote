# Unit tests for windows\common.ps1 (pure logic, runs on any OS with PowerShell).
# Run: pwsh -NoProfile -File tests/test-common.ps1
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
. (Join-Path $root 'windows\common.ps1')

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
function Assert-Equal {
    param($Expected, $Actual, [string]$What = 'value')
    if ("$Expected" -ne "$Actual") { throw "$What expected '$Expected', got '$Actual'" }
}
function Assert-True {
    param([bool]$Condition, [string]$What = 'condition')
    if (-not $Condition) { throw "$What was false" }
}

Check 'Resolve-Port accepts valid port' {
    Assert-Equal 8090 (Resolve-Port -Value '8090')
}
Check 'Resolve-Port rejects garbage, out-of-range and empty' {
    Assert-Equal 8080 (Resolve-Port -Value 'abc')
    Assert-Equal 8080 (Resolve-Port -Value '70000')
    Assert-Equal 8080 (Resolve-Port -Value '0')
    Assert-Equal 8080 (Resolve-Port -Value '')
    Assert-Equal 9000 (Resolve-Port -Value '' -Default 9000)
}

Check 'Split-HostList trims, drops empty entries' {
    $result = Split-HostList -Value ' a:1 , b ,, c '
    Assert-Equal 3 $result.Count 'count'
    Assert-Equal 'a:1,b,c' ($result -join ',')
    Assert-Equal 0 (Split-HostList -Value '').Count
}

Check 'Resolve-HostAllowList includes localhost and wildcard LAN entries' {
    $hosts = Resolve-HostAllowList -Port 8080 -LanIp '10.0.0.5' -ExtraHosts ' extra:99 ,'
    foreach ($expected in @('localhost:8080', '127.0.0.1:8080', '10.0.0.5:8080', '10.0.0.5', '10.0.0.5:*', 'extra:99')) {
        Assert-True ($hosts -contains $expected) "missing $expected"
    }
    Assert-Equal (($hosts | Select-Object -Unique).Count) $hosts.Count 'duplicates present'
}
Check 'Resolve-HostAllowList without LAN IP has no empty entries' {
    $hosts = Resolve-HostAllowList -Port 8080 -LanIp $null -ExtraHosts $null
    Assert-True ($hosts -notcontains '') 'empty host entry'
    Assert-True ($hosts -notcontains ':8080') 'malformed host entry'
    Assert-Equal 4 $hosts.Count 'count'
}
Check 'Resolve-HostAllowList ignores loopback-like LAN IPs' {
    $hosts = Resolve-HostAllowList -Port 8080 -LanIp '127.0.0.1' -ExtraHosts $null
    Assert-True ($hosts -notcontains '127.0.0.1:*') 'wildcard for loopback'
}

Check 'Read-TokenFile strips UTF-8 BOM and whitespace' {
    $file = Join-Path ([IO.Path]::GetTempPath()) ("token-" + [guid]::NewGuid().ToString('N') + ".txt")
    try {
        $text = [string][char]0xFEFF + "  abc123  " + "`r`n"
        [IO.File]::WriteAllText($file, $text, [System.Text.UTF8Encoding]::new($true))
        Assert-Equal 'abc123' (Read-TokenFile -Path $file)
    } finally { Remove-Item $file -Force -ErrorAction SilentlyContinue }
}
Check 'Read-TokenFile returns null for missing or blank files' {
    $missing = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N') + '.txt')
    Assert-True ($null -eq (Read-TokenFile -Path $missing)) 'missing file should be null'
    $blank = Join-Path ([IO.Path]::GetTempPath()) ("blank-" + [guid]::NewGuid().ToString('N') + '.txt')
    try {
        Set-Content -LiteralPath $blank -Value "   `r`n" -Encoding ASCII
        Assert-True ($null -eq (Read-TokenFile -Path $blank)) 'blank file should be null'
    } finally { Remove-Item $blank -Force -ErrorAction SilentlyContinue }
}
Check 'Resolve-Token creates a new 32-char hex token when missing' {
    $dir = Join-Path ([IO.Path]::GetTempPath()) ("tokenroot-" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $dir | Out-Null
    try {
        $token = Resolve-Token -Root $dir -CreateIfMissing
        Assert-True ($token -match '^[0-9a-f]{32}$') "unexpected token '$token'"
        Assert-Equal $token (Read-TokenFile -Path (Join-Path $dir 'token.txt'))
        Assert-Equal $token (Resolve-Token -Root $dir) 'second read should reuse file'
    } finally { Remove-Item $dir -Recurse -Force -ErrorAction SilentlyContinue }
}
Check 'Resolve-Token prefers environment token and trims it' {
    $dir = Join-Path ([IO.Path]::GetTempPath()) ("tokenroot-" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $dir | Out-Null
    try {
        Assert-Equal 'envtoken' (Resolve-Token -Root $dir -EnvToken '  envtoken  ')
        Assert-True (-not (Test-Path (Join-Path $dir 'token.txt'))) 'must not write a file when env token is set'
    } finally { Remove-Item $dir -Recurse -Force -ErrorAction SilentlyContinue }
}

Check 'Test-UsableIPv4 rejects loopback and link-local' {
    Assert-True (-not (Test-UsableIPv4 '127.0.0.1')) 'loopback'
    Assert-True (-not (Test-UsableIPv4 '169.254.10.20')) 'link-local'
    Assert-True (-not (Test-UsableIPv4 '')) 'empty'
    Assert-True (Test-UsableIPv4 '192.168.1.50') 'lan'
}
Check 'Get-LanIPv4 honours explicit override' {
    Assert-Equal '10.1.2.3' (Get-LanIPv4 -Preferred '10.1.2.3')
}
Check 'Test-LoopbackBind detects loopback bind hosts' {
    Assert-True (Test-LoopbackBind '127.0.0.1') '127.0.0.1'
    Assert-True (Test-LoopbackBind 'localhost') 'localhost'
    Assert-True (-not (Test-LoopbackBind '0.0.0.0')) '0.0.0.0'
}
Check 'Test-PortAvailable returns a boolean' {
    $value = Test-PortAvailable 6553
    Assert-True ($value -is [bool]) 'not a boolean'
}

if ($script:failures -gt 0) {
    Write-Host ""
    Write-Host "$($script:failures) test(s) failed"
    exit 1
}
Write-Host ""
Write-Host "All common.ps1 tests passed"
exit 0
