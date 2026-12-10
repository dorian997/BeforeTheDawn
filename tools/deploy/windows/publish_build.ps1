# Publishes the built mod files as a GitHub Release, so the Linux server can install them by itself
# (tools/supervisor/btd_updater.py, docs/auto-update.md). Run it on the PC that has the CoD4 Mod Tools,
# after mod.ff / common_mp.ff / the iwd files were built from the commit that is checked out in Mods\btd_revamped:
#
#   powershell -ExecutionPolicy Bypass -File publish_build.ps1
#
# What it does: checks that the commit is pushed to GitHub, hashes the files (sha256), writes the manifest
# btd-build.json (commit + hashes) and creates a release with `gh release create`. The server only
# installs releases whose files match the manifest, and moves its git checkout to exactly that commit.
#
# Needs: git, and the GitHub CLI `gh` signed in as you (`gh auth login`). Nothing secret is stored in the
# repository or in this script.
#
# -RepoDir: the git clone (default: ModDir itself); -ModDir: where mod.ff and the iwd files are.
# Optional: -BuildCommand '<command>' runs your own build step first (this script does not know how you
# call the linker). -WatchMinutes N keeps running: every N minutes it fetches origin, and when the branch
# has new commits it pulls them (fast-forward only), runs -BuildCommand and publishes; the PC must be on.
param(
    [string]$ModDir = 'F:\Program Files (x86)\Activision\Call of Duty 4 - Modern Warfare\Mods\btd_revamped',
    [string]$RepoDir = '',          # git clone of the repository, when it is not the same folder as ModDir
    [string]$Repo = 'dorian997/BeforeTheDawn-ReVamped',
    [string[]]$Files = @('mod.ff', 'common_mp.ff', 'z_btd.iwd', 'z_btd_models.iwd', 'zz_btd_thumbs.iwd'),
    [string]$Branch = 'master',
    [string]$BuildCommand = '',
    [int]$WatchMinutes = 0,
    [switch]$Force
)
$ErrorActionPreference = 'Stop'
if (-not $RepoDir) { $RepoDir = $ModDir }

function Publish-Once {
    if ($BuildCommand) {
        Write-Host "Build: $BuildCommand"
        Push-Location $ModDir
        try { Invoke-Expression $BuildCommand; if ($LASTEXITCODE) { throw "build command failed ($LASTEXITCODE)" } } finally { Pop-Location }
    }
    $commit = (git -C $RepoDir rev-parse HEAD).Trim()
    git -C $RepoDir fetch --quiet origin
    if (-not (git -C $RepoDir branch -r --contains $commit)) { throw "Commit $commit is not on GitHub: push it first." }
    if (-not $Force -and (git -C $RepoDir status --porcelain --untracked-files=no)) {
        throw 'The repository folder has uncommitted changes to tracked files; the build would not match the commit. Commit/stash them, or use -Force.'
    }
    $commitTime = [DateTimeOffset]::FromUnixTimeSeconds([int64](git -C $RepoDir log -1 --format=%ct $commit).Trim()).UtcDateTime
    $entries = @(); $paths = @()
    foreach ($n in $Files) {
        $p = Join-Path $ModDir $n
        if (-not (Test-Path $p)) { if ($n -eq 'mod.ff') { throw "mod.ff not found in $ModDir" } else { Write-Host "skipping $n (not found)"; continue } }
        $item = Get-Item $p
        if ($n -eq 'mod.ff' -and -not $Force -and $item.LastWriteTimeUtc -lt $commitTime) {
            throw "mod.ff ($($item.LastWriteTimeUtc.ToString('u'))) is older than the commit ($($commitTime.ToString('u'))): rebuild it, or use -Force."
        }
        $entries += [ordered]@{ name = $n; sha256 = (Get-FileHash $p -Algorithm SHA256).Hash.ToLower(); size = $item.Length }
        $paths += $p
    }
    $tag = 'build-{0}-{1}' -f (Get-Date).ToUniversalTime().ToString('yyyyMMdd-HHmmss'), $commit.Substring(0, 7)
    $manifest = [ordered]@{ format = 1; commit = $commit; built = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'); files = $entries }
    $mf = Join-Path ([IO.Path]::GetTempPath()) 'btd-build.json'
    [IO.File]::WriteAllText($mf, ($manifest | ConvertTo-Json -Depth 5), (New-Object Text.UTF8Encoding $false))
    Write-Host "Publishing $tag ($($entries.Count) files) to $Repo ..."
    gh release create $tag --repo $Repo --title $tag --notes "Build of commit $commit. Installed automatically by the server updater." --latest $mf @paths
    if ($LASTEXITCODE) { throw 'gh release create failed' }
    Write-Host "Done: $tag. The server installs it within its check interval, as soon as no match is running."
}

if (-not (Get-Command gh -ErrorAction SilentlyContinue)) { throw 'GitHub CLI (gh) not found: https://cli.github.com, then run: gh auth login' }
if (-not (Test-Path (Join-Path $RepoDir '.git'))) { throw "$RepoDir is not a git checkout of the mod repository (use -RepoDir)." }

if ($WatchMinutes -le 0) { Publish-Once; return }
if (-not $BuildCommand) { throw '-WatchMinutes needs -BuildCommand (how to build mod.ff and the iwd files).' }
$published = (git -C $RepoDir rev-parse HEAD).Trim()
while ($true) {
    git -C $RepoDir fetch --quiet origin
    $remote = (git -C $RepoDir rev-parse "origin/$Branch").Trim()
    if ($remote -ne $published) {
        try { git -C $RepoDir merge --ff-only "origin/$Branch" | Out-Null; Publish-Once; $published = (git -C $RepoDir rev-parse HEAD).Trim() }
        catch { Write-Host "Round failed: $_" -ForegroundColor Red }
    }
    Start-Sleep -Seconds ($WatchMinutes * 60)
}
