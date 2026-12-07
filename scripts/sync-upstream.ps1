<#
.SYNOPSIS
    Rebases this fork's patches onto a newer upstream Gitea tag.

.DESCRIPTION
    Creates branch patches/<ToTag> from the upstream tag and cherry-picks every
    commit that our patches/<FromTag> branch adds on top of <FromTag>.

    Typically the only conflict is routers/web/repo/projects.go. After fixing it:

        git add <files>
        git cherry-pick --continue
        # then re-run:
        .\scripts\sync-upstream.ps1 -FromTag <FromTag> -ToTag <ToTag> -Resume

.PARAMETER FromTag
    Base tag of the existing patch branch, for example v28.4.0.

.PARAMETER ToTag
    New upstream tag, for example v28.5.0.

.PARAMETER Resume
    Continue cherry-picking after a conflict was resolved manually.

.EXAMPLE
    .\scripts\sync-upstream.ps1 -FromTag v28.4.0 -ToTag v28.5.0
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$FromTag,

    [Parameter(Mandatory = $true)]
    [string]$ToTag,

    [switch]$Resume
)

$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$fromBranch = "patches/$FromTag"
$toBranch = "patches/$ToTag"

Push-Location $repo
try {
    if (-not $Resume) {
        git rev-parse --verify --quiet "refs/tags/$ToTag" | Out-Null
        if ($LASTEXITCODE -ne 0) {
            Write-Host "Fetching upstream tags ..."
            git fetch --tags upstream
            if ($LASTEXITCODE -ne 0) { throw 'git fetch upstream failed.' }
        }

        git rev-parse --verify --quiet "refs/heads/$fromBranch" | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "Branch $fromBranch not found." }
        git rev-parse --verify --quiet "refs/heads/$toBranch" | Out-Null
        if ($LASTEXITCODE -eq 0) { throw "Branch $toBranch already exists; delete it or use -Resume." }

        $commits = @(git rev-list --reverse "$FromTag..$fromBranch")
        if ($LASTEXITCODE -ne 0) { throw "Cannot list commits in $fromBranch." }
        if ($commits.Count -eq 0) { throw "No commits between $FromTag and $fromBranch." }

        Write-Host ("Creating {0} from {1} ({2} commits to carry over)" -f $toBranch, $ToTag, $commits.Count)
        git checkout -b $toBranch $ToTag
        if ($LASTEXITCODE -ne 0) { throw "git checkout -b $toBranch $ToTag failed." }
    }

    $pending = @(git rev-list --reverse "$ToTag..$toBranch")
    # On first run HEAD is the tag itself; cherry-pick the listed upstream of it.
    if (-not $Resume) {
        $pending = $commits
    }

    $stopped = $false
    foreach ($c in $pending) {
        $subject = (git log -1 --format=%s $c)
        Write-Host "Cherry-picking $($c.Substring(0,8)) $subject"
        git cherry-pick -x $c
        if ($LASTEXITCODE -ne 0) {
            $stopped = $true
            Write-Warning "Conflict in $c. Fix the files, then:"
            Write-Host '  git add <files>'
            Write-Host '  git cherry-pick --continue'
            Write-Host ("  .\scripts\sync-upstream.ps1 -FromTag {0} -ToTag {1} -Resume" -f $FromTag, $ToTag)
            break
        }
    }

    if (-not $stopped) {
        Write-Host ''
        Write-Host 'Checking that the patched packages compile ...'
        & go build -tags 'bindata sqlite sqlite_unlock_notify' ./modules/setting/... ./routers/web/repo/... 2>&1 | Write-Host
        if ($LASTEXITCODE -ne 0) {
            Write-Warning 'Compilation failed. Fix the patches, commit, then rerun the check.'
        }
        Write-Host ''
        Write-Host ("Branch {0} is ready. Verify and push:" -f $toBranch)
        Write-Host ("  git push origin {0}" -f $toBranch)
        Write-Host ("  .\scripts\build-patched.ps1 -Version {0}" -f $ToTag.TrimStart('v'))
    }
}
finally {
    Pop-Location
}
