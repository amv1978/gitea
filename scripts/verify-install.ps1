<#
.SYNOPSIS
    Smoke-checks a running patched Gitea instance.

.DESCRIPTION
    Verifies the version/tags reported by the API, that the web UI answers, and
    that the custom board stylesheet is served (the Done drop-zone depends on it).

.PARAMETER BaseUrl
    Base URL of the instance, https://quark.msk.ru:13000 by default.

.PARAMETER ExpectedVersion
    Expected version prefix, for example 28.4.0. Skipped when empty.

.EXAMPLE
    .\scripts\verify-install.ps1 -ExpectedVersion 28.4.0
#>
[CmdletBinding()]
param(
    [string]$BaseUrl = 'https://quark.msk.ru:13000',

    [string]$ExpectedVersion = '',

    [string]$Curl = 'curl.exe'
)

$ErrorActionPreference = 'Stop'
$BaseUrl = $BaseUrl.TrimEnd('/')
$failed = 0

function Get-StatusCode([string]$Url) {
    $code = & $Curl -k -s -o NUL -w '%{http_code}' -m 20 $Url
    if ($LASTEXITCODE -ne 0 -or -not $code) { return '000' }
    return $code
}

Write-Host "Checking $BaseUrl"

$versionJson = & $Curl -k -s -m 20 "$BaseUrl/api/v1/version"
if ($LASTEXITCODE -ne 0 -or -not $versionJson) {
    Write-Host '  API /api/v1/version: FAIL (no response)'
    $failed++
}
else {
    $version = ($versionJson | ConvertFrom-Json).version
    if ($ExpectedVersion -and $version -ne $ExpectedVersion) {
        Write-Host "  API version: FAIL (got $version, expected $ExpectedVersion)"
        $failed++
    }
    else {
        Write-Host "  API version: OK ($version)"
    }
}

$checks = @(
    @{ Name = 'web UI'; Url = "$BaseUrl/"; Expect = '200' },
    @{ Name = 'custom board CSS'; Url = "$BaseUrl/assets/custom/project-done-drop.css"; Expect = '200' },
    @{ Name = 'healthz'; Url = "$BaseUrl/api/healthz"; Expect = '200' }
)

foreach ($c in $checks) {
    $code = Get-StatusCode $c.Url
    if ($code -eq $c.Expect) {
        Write-Host ("  {0}: OK ({1})" -f $c.Name, $code)
    }
    else {
        Write-Host ("  {0}: FAIL (HTTP {1})" -f $c.Name, $code)
        $failed++
    }
}

if ($failed -gt 0) {
    Write-Host ''
    Write-Host "$failed check(s) failed." -ForegroundColor Red
    exit 1
}

Write-Host ''
Write-Host 'All checks passed.' -ForegroundColor Green
Write-Host 'Manual checks:'
Write-Host '  - a new issue with a long description arrives in Telegram as a collapsed block'
Write-Host '  - on the project board the Done column is hidden, and dragging a card shows the Done drop bar'
