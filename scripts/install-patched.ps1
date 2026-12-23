<#
.SYNOPSIS
    Installs a patched Gitea binary over the existing service installation.

.DESCRIPTION
    Requires elevation. Stops the service, keeps the current gitea.exe as
    gitea-<current version>-patched.exe, swaps in the new binary, starts the
    service and records the result in a log file.

    Safe to re-run: a stopped service is not an error, and an existing backup is
    kept as is.

.PARAMETER Binary
    Path to the new gitea executable.

.PARAMETER InstallDir
    Gitea installation directory, D:\Tools\gitea by default.

.PARAMETER ServiceName
    Windows service name, gitea by default.

.PARAMETER LogPath
    Result log, gitea-install.log next to the binary by default.

.EXAMPLE
    .\scripts\install-patched.ps1 -Binary .\dist\gitea-patched-28.4.0-windows-amd64.exe
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$Binary,

    [string]$InstallDir = 'D:\Tools\gitea',

    [string]$ServiceName = 'gitea',

    [string]$LogPath
)

$ErrorActionPreference = 'Stop'

$binaryPath = (Resolve-Path $Binary).Path
if (-not $LogPath) {
    $LogPath = Join-Path (Split-Path -Parent $binaryPath) 'gitea-install.log'
}
Set-Content -Path $LogPath -Value "install $(Get-Date -Format s) from $binaryPath" -Encoding utf8

function Write-Log([string]$Message) {
    Write-Host $Message
    Add-Content -Path $LogPath -Value $Message -Encoding utf8
}

try {
    $target = Join-Path $InstallDir 'gitea.exe'
    $oldVersion = (& $target --version 2>&1 | Out-String).Trim()
    Write-Log "current: $oldVersion"
    $newVersion = (& $binaryPath --version 2>&1 | Out-String).Trim()
    Write-Log "new: $newVersion"

    $status = (Get-Service -Name $ServiceName).Status
    if ($status -ne 'Stopped') {
        Write-Log "stopping $ServiceName (was $status)"
        Stop-Service -Name $ServiceName -Force
        (Get-Service -Name $ServiceName).WaitForStatus('Stopped', [TimeSpan]::FromSeconds(120))
    }
    Write-Log "service stopped"

    $backup = Join-Path $InstallDir ("gitea-{0}-patched.exe" -f (($oldVersion -split ' ')[2]))
    if ((-not (Test-Path $backup)) -and ($oldVersion -ne $newVersion)) {
        Copy-Item $target $backup
        Write-Log "backup: $backup"
    }

    # The executable handle can outlive the stopped service by a few seconds.
    for ($attempt = 1; ; $attempt++) {
        try {
            Copy-Item $binaryPath $target -Force
            break
        }
        catch {
            if ($attempt -ge 30) { throw }
            Start-Sleep -Seconds 1
        }
    }
    Write-Log "installed: $target"

    Write-Log "starting $ServiceName"
    Start-Service -Name $ServiceName
    (Get-Service -Name $ServiceName).WaitForStatus('Running', [TimeSpan]::FromSeconds(180))

    Write-Log "status: $((Get-Service -Name $ServiceName).Status)"
    Write-Log "running: $((& $target --version 2>&1 | Out-String).Trim())"
    Write-Log 'done'
}
catch {
    Write-Log ("ERROR: {0}" -f $_.Exception.Message)
    exit 1
}
