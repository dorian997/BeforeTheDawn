# Fully automatic builds: watches the repository, and when master has new commits that need a build it
# pulls them, builds mod.ff / the iwd files with YOUR build command, and publishes a release with
# publish_build.ps1. The server installs the release by itself (docs/auto-update.md). Needs the PC to be on.
#
# One-time setup (PowerShell as your normal user, after `gh auth login`):
#   powershell -ExecutionPolicy Bypass -File F:\BeforeTheDawn-ReVamped\tools\deploy\windows\auto_publish.ps1 -Install `
#       -BuildCommand 'powershell -ExecutionPolicy Bypass -File F:\btd-build\build_mod.ps1'
# That registers the scheduled task "BTD auto publish" (starts at logon, restarts if it stops) and starts it.
# Remove it with -Uninstall. Log: %LOCALAPPDATA%\btd-publish\auto_publish.log. Run it once in a console without
# -Install to watch it work (Ctrl+C stops it).
#
# BuildCommand is run from RepoDir after the pull, with the environment variables BTD_REPO_DIR, BTD_MOD_DIR
# and BTD_COMMIT set. It has to leave a NEW mod.ff (and the iwd files) in ModDir and exit with code 0; this script
# does not know how you call the linker. Safety: no build when the previous one is still running (one instance
# only), nothing is published when the build fails, exits non-zero or leaves a mod.ff that is older than the
# build start, and a commit that failed is not retried for 60 minutes (a newer commit is tried at once).
# Commits that only touch README, docs/, tools/ and similar (no sourcecode/, custom_weapons/, custom_bosses/,
# mod.csv, source.iwd) do not trigger a build; the server follows those on its own (updates.follow_master).
param(
    [string]$RepoDir = 'F:\BeforeTheDawn-ReVamped',
    [string]$ModDir = 'F:\Program Files (x86)\Activision\Call of Duty 4 - Modern Warfare\Mods\btd_revamped',
    [string]$BuildCommand = '',
    [string]$Branch = 'master',
    [int]$IntervalMinutes = 5,
    [switch]$Install,
    [switch]$Uninstall
)
$ErrorActionPreference = 'Stop'
$task = 'BTD auto publish'
$stateDir = Join-Path $env:LOCALAPPDATA 'btd-publish'
New-Item -ItemType Directory -Force $stateDir | Out-Null
$stateFile = Join-Path $stateDir 'state.json'
$logFile = Join-Path $stateDir 'auto_publish.log'
$publish = Join-Path $PSScriptRoot 'publish_build.ps1'
$buildPrefixes = @('sourcecode/', 'custom_weapons/', 'custom_bosses/', 'mod.csv', 'source.iwd')

function Log($m) { $l = '{0} {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $m; Write-Host $l; Add-Content -Path $logFile -Value $l }

if ($Uninstall) { Unregister-ScheduledTask -TaskName $task -Confirm:$false -ErrorAction SilentlyContinue; Write-Host 'Removed.'; return }
if ($Install) {
    if (-not $BuildCommand) { throw '-Install needs -BuildCommand.' }
    $argLine = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}" -RepoDir "{1}" -ModDir "{2}" -Branch {3} -IntervalMinutes {4} -BuildCommand "{5}"' -f `
        $PSCommandPath, $RepoDir, $ModDir, $Branch, $IntervalMinutes, ($BuildCommand -replace '"', '\"')
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $argLine
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable `
        -RestartCount 99 -RestartInterval (New-TimeSpan -Minutes 5) -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew
    Register-ScheduledTask -TaskName $task -Action $action -Trigger $trigger -Settings $settings -Force | Out-Null
    Start-ScheduledTask -TaskName $task
    Write-Host "Task '$task' registered and started. Log: $logFile"
    return
}

if (-not $BuildCommand) { throw 'BuildCommand is required (how mod.ff and the iwd files are built).' }
foreach ($t in 'git', 'gh') { if (-not (Get-Command $t -ErrorAction SilentlyContinue)) { throw "$t not found" } }
if (-not (Test-Path (Join-Path $RepoDir '.git'))) { throw "$RepoDir is not a git clone: git clone https://github.com/dorian997/BeforeTheDawn-ReVamped $RepoDir" }

$mutex = New-Object Threading.Mutex($false, 'Global\btd-auto-publish')
if (-not $mutex.WaitOne(0)) { Write-Host 'Another auto_publish is already running.'; return }

function Get-State { if (Test-Path $stateFile) { try { return Get-Content $stateFile -Raw | ConvertFrom-Json } catch { } }; return [pscustomobject]@{ published = ''; failed = ''; failedAt = '' } }
function Save-State($s) { $s | ConvertTo-Json | Set-Content $stateFile -Encoding UTF8 }

function Round {
    git -C $RepoDir fetch --quiet origin $Branch
    $remote = (git -C $RepoDir rev-parse "origin/$Branch").Trim()
    $state = Get-State
    if ($remote -eq $state.published) { return }
    if ($remote -eq $state.failed -and ((Get-Date) - [datetime]$state.failedAt).TotalMinutes -lt 60) { return }
    $head = (git -C $RepoDir rev-parse HEAD).Trim()
    if (git -C $RepoDir status --porcelain --untracked-files=no) { Log 'Repository folder has local changes to tracked files; skipping (no build).'; return }
    if ($head -ne $remote) {
        git -C $RepoDir merge --ff-only "origin/$Branch" | Out-Null
        if ($LASTEXITCODE) { Log 'Fast-forward failed (local commits?); skipping.'; return }
    }
    # does anything between the last published commit and now need a build?
    $needs = $true
    if ($state.published) {
        $names = @(git -C $RepoDir diff --name-only $state.published $remote 2>$null)
        if ($LASTEXITCODE -eq 0) { $needs = [bool]($names | Where-Object { $n = $_; $buildPrefixes | Where-Object { $n.StartsWith($_) } }) }
    }
    if (-not $needs) { Log "Commit $($remote.Substring(0,7)) needs no build."; $state.published = $remote; Save-State $state; return }

    Log "Building $($remote.Substring(0,7)) ..."
    $started = Get-Date
    try {
        $env:BTD_REPO_DIR = $RepoDir; $env:BTD_MOD_DIR = $ModDir; $env:BTD_COMMIT = $remote
        Push-Location $RepoDir
        try {
            $global:LASTEXITCODE = 0
            $buildOut = (Invoke-Expression "$BuildCommand 2>&1" | Out-String)
            $code = $LASTEXITCODE
        } finally { Pop-Location }
        Set-Content -Path (Join-Path $stateDir 'last_build_output.txt') -Value $buildOut -Encoding UTF8
        ($buildOut -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -Last 15) | ForEach-Object { Log "  build: $_" }
        if ($code) { throw "build command exited with $code" }
        $mod = Get-Item (Join-Path $ModDir 'mod.ff') -ErrorAction Stop
        if ($mod.LastWriteTime -lt $started) { throw 'mod.ff was not rewritten by the build' }
        Log 'Build ok, publishing ...'
        & $publish -ModDir $ModDir -RepoDir $RepoDir -Branch $Branch
        $state.published = $remote; $state.failed = ''; Save-State $state
        Log "Published $($remote.Substring(0,7))."
    } catch {
        Log "FAILED for $($remote.Substring(0,7)): $_"
        $state.failed = $remote; $state.failedAt = (Get-Date).ToString('o'); Save-State $state
    }
}

Log "Watching $Branch of $RepoDir every $IntervalMinutes min."
while ($true) {
    try { Round } catch { Log "Round error: $_" }
    Start-Sleep -Seconds ($IntervalMinutes * 60)
}
