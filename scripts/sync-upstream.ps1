<#
.SYNOPSIS
    Rebases this fork's patches onto a newer upstream Gitea tag.

.DESCRIPTION
    Creates branch patches/<ToTag> from the upstream tag and cherry-picks every
    commit that our patches/<FromTag> branch adds on top of <FromTag>.

    If a cherry-pick conflicts, fix the files, run:

        git add <files>
        git cherry-pick --continue

    and then re-run this script with -Resume.

.PARAMETER FromTag
    Base tag of the existing patch branch, for example v28.5.0.

.PARAMETER ToTag
    New upstream tag, for example v28.6.0.

.PARAMETER Resume
    Continue after a conflict was resolved and committed manually.

.PARAMETER SkipCompileCheck
    Do not run the go build check on the packages touched by the patches.

.EXAMPLE
    .\scripts\sync-upstream.ps1 -FromTag v28.5.0 -ToTag v28.6.0
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$FromTag,

    [Parameter(Mandatory = $true)]
    [string]$ToTag,

    [switch]$Resume,

    [switch]$SkipCompileCheck
)

$ErrorActionPreference = 'Stop'

function Invoke-Git {
    param([Parameter(ValueFromRemainingArguments = $true)][string[]]$GitArgs)

    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $output = & git @GitArgs 2>&1
        $code = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previous
    }
    return [pscustomobject]@{ Code = $code; Output = @($output) }
}

$repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$fromBranch = "patches/$FromTag"
$toBranch = "patches/$ToTag"

Push-Location $repo
try {
    if ((Invoke-Git rev-parse --verify --quiet CHERRY_PICK_HEAD).Code -eq 0) {
        throw 'A cherry-pick is still in progress. Resolve it with "git cherry-pick --continue" first.'
    }

    if (-not $Resume) {
        if ((Invoke-Git rev-parse --verify --quiet "refs/tags/$ToTag").Code -ne 0) {
            Write-Host 'Fetching upstream tags ...'
            $r = Invoke-Git fetch --tags upstream
            if ($r.Code -ne 0) { $r.Output | ForEach-Object { Write-Host $_ }; throw 'git fetch upstream failed.' }
        }
        if ((Invoke-Git rev-parse --verify --quiet "refs/heads/$fromBranch").Code -ne 0) { throw "Branch $fromBranch not found." }
        if ((Invoke-Git rev-parse --verify --quiet "refs/heads/$toBranch").Code -eq 0) { throw "Branch $toBranch already exists; delete it or use -Resume." }

        $r = Invoke-Git rev-list --reverse "$FromTag..$fromBranch"
        if ($r.Code -ne 0) { throw "Cannot list commits in $fromBranch." }
        if ($r.Output.Count -eq 0) { throw "No commits between $FromTag and $fromBranch." }

        Write-Host ("Creating {0} from {1} ({2} commits to carry over)" -f $toBranch, $ToTag, $r.Output.Count)
        $r = Invoke-Git checkout -b $toBranch $ToTag
        if ($r.Code -ne 0) { $r.Output | ForEach-Object { Write-Host $_ }; throw "git checkout -b $toBranch $ToTag failed." }
    }

    $original = (Invoke-Git rev-list --reverse "$FromTag..$fromBranch").Output
    $log = (Invoke-Git log --format=%B "$ToTag..$toBranch").Output -join "`n"
    $pending = @($original | Where-Object { $log -notmatch [regex]::Escape("cherry picked from commit $_") })
    if ($pending.Count -eq 0) {
        Write-Host 'All commits are already carried over.'
    }

    $stopped = $false
    foreach ($c in $pending) {
        $subject = (Invoke-Git log -1 --format=%s $c).Output[0]
        Write-Host "Cherry-picking $($c.Substring(0,8)) $subject"
        $r = Invoke-Git cherry-pick -x $c
        if ($r.Code -ne 0) {
            $r.Output | ForEach-Object { Write-Host $_ }
            $stopped = $true
            Write-Warning "Conflict in $c. Fix the files, then:"
            Write-Host '  git add <files>'
            Write-Host '  git cherry-pick --continue'
            Write-Host ("  .\scripts\sync-upstream.ps1 -FromTag {0} -ToTag {1} -Resume" -f $FromTag, $ToTag)
            exit 2
        }
    }

    if ($stopped) { return }

    Write-Host ''
    Write-Host ("Branch {0} carries {1} commits on top of {2}." -f $toBranch, $original.Count, $ToTag)
    $stat = Invoke-Git diff --stat "$ToTag..HEAD"
    $stat.Output | ForEach-Object { Write-Host $_ }

    $touched = (Invoke-Git diff --name-only "$ToTag..HEAD").Output
    $unexpected = @($touched | Where-Object {
        $_ -notmatch '^(services/webhook/telegram\.go|modules/setting/project\.go|routers/web/repo/projects\.go|templates/projects/view\.tmpl|PATCHED_FORK\.md|\.github/workflows/build-patched\.yml|custom/.*|scripts/.*|patches/.*)$'
    })
    if ($unexpected.Count -gt 0) {
        Write-Warning ("Upstream files unexpectedly changed by the carry-over: {0}" -f ($unexpected -join ', '))
    }

    if (-not $SkipCompileCheck) {
        $go = Get-Command go -ErrorAction SilentlyContinue
        if (-not $go) {
            Write-Warning 'go is not on PATH; skipping the compile check.'
        }
        else {
            Write-Host ''
            Write-Host 'Checking that the patched packages compile ...'
            $r = Invoke-Git build -tags 'bindata sqlite sqlite_unlock_notify' ./modules/setting/... ./routers/web/repo/...
            if ($r.Code -ne 0) {
                $r.Output | ForEach-Object { Write-Host $_ }
                Write-Warning 'Compilation failed. Fix the patches, commit, then re-run with -Resume.'
                exit 1
            }
            Write-Host 'Compile check passed.'
        }
    }

    Write-Host ''
    Write-Host ("Verify and push: git push origin {0}" -f $toBranch)
    Write-Host ("Build: .\scripts\build-patched.ps1 -Version {0}" -f $ToTag.TrimStart('v'))
}
finally {
    Pop-Location
}
