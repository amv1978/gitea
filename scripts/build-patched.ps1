<#
.SYNOPSIS
    Builds a patched Gitea binary from this fork.

.DESCRIPTION
    The patched templates must be baked into modules/templates/bindata.dat, and a
    plain source checkout has no frontend assets. So the script:

      1. extracts frontend assets (public/) from the official release binary of
         the same version;
      2. runs go generate -tags bindata for templates/public/options/migration;
      3. builds with -tags "bindata sqlite sqlite_unlock_notify".

.PARAMETER Version
    Gitea version to build, for example 28.4.0 or v28.4.0.

.PARAMETER AssetsFrom
    Path to an official Gitea binary of the same version (used only to extract
    assets). When omitted, the official Windows amd64 release is downloaded.

.PARAMETER OutputDir
    Output directory, dist/ by default.

.PARAMETER GoExe
    Go executable to use, "go" by default.

.EXAMPLE
    .\scripts\build-patched.ps1 -Version 28.4.0

.EXAMPLE
    .\scripts\build-patched.ps1 -Version 28.4.0 -AssetsFrom D:\Tools\gitea\gitea-28.4.0-unpatched.exe
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$Version,

    [string]$AssetsFrom,

    [string]$OutputDir,

    [string]$GoExe = 'go',

    [switch]$SkipAssetExtract
)

$ErrorActionPreference = 'Stop'

# Windows PowerShell turns native stderr output into terminating errors under
# Stop, while go and gitea print progress there. Run them separately and return
# only the exit code, printing the captured output when the call fails.
function Invoke-Native {
    param([string]$FilePath, [string[]]$Arguments)

    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $output = & $FilePath @Arguments 2>&1
        $code = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previous
    }
    if ($code -ne 0) {
        $output | ForEach-Object { Write-Host $_ }
    }
    return $code
}

$repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$ver = $Version.TrimStart('v')
$tags = 'bindata,sqlite,sqlite_unlock_notify'

if (-not $OutputDir) {
    $OutputDir = Join-Path $repo 'dist'
}
New-Item -ItemType Directory -Force $OutputDir | Out-Null
$outFile = Join-Path $OutputDir ("gitea-patched-{0}-windows-amd64.exe" -f $ver)

Push-Location $repo
try {
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $goVersion = (& $GoExe version 2>&1 | Out-String).Trim()
    $goExit = $LASTEXITCODE
    $ErrorActionPreference = $previous
    if ($goExit -ne 0) {
        throw "Cannot run '$GoExe'. Install Go 1.27.x and put it on PATH (or pass -GoExe)."
    }
    Write-Host "Using $goVersion"
    if ($goVersion -notmatch 'go1\.(2[7-9]|[3-9][0-9])') {
        Write-Warning "go.mod requires Go 1.27+ (toolchain go1.27.4); build may fail."
    }

    if ($SkipAssetExtract) {
        Write-Host 'Skipping asset extraction (-SkipAssetExtract): expecting public/assets to be ready.'
    }
    else {
        if (-not $AssetsFrom) {
            $url = "https://dl.gitea.com/gitea/$ver/gitea-$ver-windows-amd64.exe"
            $AssetsFrom = Join-Path $env:TEMP "gitea-$ver-official.exe"
            if (-not (Test-Path $AssetsFrom)) {
                Write-Host "Downloading official binary: $url"
                [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
                Invoke-WebRequest -Uri $url -OutFile $AssetsFrom -UseBasicParsing
            }
        }
        if (-not (Test-Path $AssetsFrom)) {
            throw "Official binary not found: $AssetsFrom"
        }

        $tmp = Join-Path $env:TEMP "gitea-embedded-$ver"
        if (Test-Path $tmp) {
            Remove-Item $tmp -Recurse -Force
        }
        New-Item -ItemType Directory -Force $tmp | Out-Null

        Write-Host "Extracting embedded assets from $AssetsFrom"
        $exit = Invoke-Native $AssetsFrom @('embedded', 'extract', '--destination', $tmp, '--overwrite', '**')
        if ($exit -ne 0) {
            throw "Asset extraction failed (exit $exit). Is this a Gitea binary of version $ver?"
        }

        $srcPublic = Join-Path $tmp 'public'
        if (-not (Test-Path (Join-Path $srcPublic 'assets\.vite\manifest.json'))) {
            Write-Warning "No public/assets/.vite/manifest.json in the extracted assets; the build may produce a binary without frontend assets."
        }
        New-Item -ItemType Directory -Force (Join-Path $repo 'public') | Out-Null
        Copy-Item (Join-Path $srcPublic '*') (Join-Path $repo 'public') -Recurse -Force
        Write-Host 'Frontend assets copied to public/.'
    }

    Write-Host 'Running go generate -tags bindata ...'
    $exit = Invoke-Native $GoExe @('generate', '-tags', 'bindata',
        './modules/migration', './modules/options', './modules/public', './modules/templates')
    if ($exit -ne 0) {
        throw "go generate failed (exit $exit)."
    }

    Write-Host 'Building ...'
    $ldflags = "-s -w -X main.Version=$ver -X main.Tags=$tags"
    $exit = Invoke-Native $GoExe @('build', '-trimpath', '-tags', 'bindata sqlite sqlite_unlock_notify',
        '-ldflags', $ldflags, '-o', $outFile, '.')
    if ($exit -ne 0) {
        throw "go build failed (exit $exit)."
    }

    $item = Get-Item $outFile
    $hash = (Get-FileHash $outFile -Algorithm SHA256).Hash.ToLower()
    Write-Host ''
    Write-Host ("Built {0} ({1:N0} bytes)" -f $item.FullName, $item.Length)
    Write-Host "SHA256 $hash"
    Write-Host ''
    Write-Host 'Note: asset extraction rewrites files under public/. To drop the changes:'
    Write-Host '  git checkout -- public; git clean -fd public'
}
finally {
    Pop-Location
}
