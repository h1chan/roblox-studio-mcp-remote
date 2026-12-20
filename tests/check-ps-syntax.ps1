# Parse every .ps1 file under windows\ and fail on any syntax error.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$failed = $false
Get-ChildItem (Join-Path $root 'windows') -Filter '*.ps1' | ForEach-Object {
    $tokens = $null; $errors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($_.FullName, [ref]$tokens, [ref]$errors)
    if ($errors -and $errors.Count -gt 0) {
        $failed = $true
        Write-Host "SYNTAX ERRORS in $($_.FullName):"
        $errors | ForEach-Object { Write-Host "  $($_.Extent.StartLineNumber): $($_.Message)" }
    } else {
        Write-Host "OK: $($_.Name)"
    }
}
if ($failed) { exit 1 }
exit 0
