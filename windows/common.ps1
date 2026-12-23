# Shared helpers, dot-sourced by setup.ps1 and start-proxy.ps1.
# Keep this file free of side effects so it can be unit-tested.

function Read-TokenFile {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    $raw = Get-Content -LiteralPath $Path -Raw -ErrorAction SilentlyContinue
    if ($null -eq $raw) { return $null }
    # Notepad likes to add a UTF-8 BOM and trailing newlines; both break auth.
    $raw = $raw.Trim([char]0xFEFF, ' ', "`t", "`r", "`n")
    if ([string]::IsNullOrWhiteSpace($raw)) { return $null }
    return $raw
}

function Resolve-Token {
    param(
        [Parameter(Mandatory)][string]$Root,
        [string]$EnvToken,
        [switch]$CreateIfMissing
    )
    $token = $null
    if ($EnvToken) { $token = $EnvToken.Trim([char]0xFEFF, ' ', "`t", "`r", "`n") }
    if (-not $token) { $token = Read-TokenFile -Path (Join-Path $Root 'token.txt') }
    if (-not $token -and $CreateIfMissing) {
        $token = [guid]::NewGuid().ToString('N')
        Set-Content -LiteralPath (Join-Path $Root 'token.txt') -Value $token -Encoding ASCII
    }
    return $token
}

function Resolve-Port {
    param([string]$Value, [int]$Default = 8080)
    $parsed = 0
    if ([int]::TryParse($Value, [ref]$parsed) -and $parsed -ge 1 -and $parsed -le 65535) {
        return $parsed
    }
    return $Default
}

function Split-HostList {
    param([string]$Value)
    if (-not $Value) { return @() }
    return @($Value -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
}

function Test-UsableIPv4 {
    param([string]$Address)
    if (-not $Address) { return $false }
    if ($Address -like '127.*' -or $Address -like '169.254.*') { return $false }
    return $true
}

function Resolve-HostAllowList {
    param([int]$Port, [string]$LanIp, [string]$ExtraHosts)
    $hosts = [System.Collections.Generic.List[string]]::new()
    foreach ($h in @("localhost:$Port", 'localhost', "127.0.0.1:$Port", '127.0.0.1')) { $hosts.Add($h) }
    if (Test-UsableIPv4 $LanIp) {
        foreach ($h in @("$LanIp`:$Port", $LanIp, "$LanIp`:*")) { $hosts.Add($h) }
    }
    foreach ($h in (Split-HostList $ExtraHosts)) { $hosts.Add($h) }
    return @($hosts | Select-Object -Unique)
}

function Get-LanIPv4 {
    param([string]$Preferred)
    if ($Preferred) { return $Preferred }

    $candidates = @()
    try {
        # Prefer the interface that owns the default route; this avoids
        # picking a VPN/virtual adapter on multi-homed machines.
        $route = Get-NetRoute -AddressFamily IPv4 -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue |
            Sort-Object RouteMetric | Select-Object -First 1
        if ($route) {
            $candidates = @(Get-NetIPAddress -InterfaceIndex $route.InterfaceIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue |
                Where-Object { Test-UsableIPv4 $_.IPAddress } |
                ForEach-Object { $_.IPAddress })
        }
    } catch {
        Write-Verbose "Default-route lookup failed: $($_.Exception.Message)"
    }

    if (-not $candidates) {
        try {
            $candidates = @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
                Where-Object { Test-UsableIPv4 $_.IPAddress } |
                ForEach-Object { $_.IPAddress })
        } catch {
            Write-Verbose "LAN IPv4 enumeration failed: $($_.Exception.Message)"
        }
    }

    return ($candidates | Select-Object -First 1)
}

function Enable-EmbeddedSite {
    # Embeddable Python ships with site-packages disabled in python*._pth.
    # Enable it in place; safe to call repeatedly.
    param([Parameter(Mandatory)][string]$RuntimeDir)
    $pthFile = Get-ChildItem -LiteralPath $RuntimeDir -Filter 'python*._pth' -ErrorAction SilentlyContinue |
        Select-Object -First 1
    if (-not $pthFile) { throw "python*._pth not found in $RuntimeDir" }
    $pth = @(Get-Content -LiteralPath $pthFile.FullName)
    $pth = $pth -replace '^#\s*import site', 'import site'
    if ($pth -notcontains 'Lib\site-packages') { $pth += 'Lib\site-packages' }
    Set-Content -LiteralPath $pthFile.FullName -Value $pth -Encoding ASCII
}

function Test-PipAvailable {
    # Windows PowerShell 5.1 turns native stderr into a terminating error when
    # $ErrorActionPreference is 'Stop' and output is redirected. A missing pip
    # prints to stderr, so relax the preference locally and rely on the exit code.
    param([Parameter(Mandatory)][string]$PythonExe)
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & $PythonExe -m pip --version *> $null
        return ($LASTEXITCODE -eq 0)
    } catch {
        return $false
    } finally {
        $ErrorActionPreference = $previous
    }
}

function Test-PortAvailable {
    param([int]$Port)
    try {
        $listening = @(Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue)
        return ($listening.Count -eq 0)
    } catch {
        # Cmdlet unavailable (very old Windows): assume the port is free.
        return $true
    }
}

function Test-LoopbackBind {
    param([string]$BindHost)
    return ($BindHost -eq '127.0.0.1' -or $BindHost -eq 'localhost' -or $BindHost -eq '::1')
}
