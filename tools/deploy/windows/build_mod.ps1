# Builds the mod on the PC without manual steps: puts the GSC scripts of the repository clone into
# z_btd.iwd, runs the CoD4 Mod Tools linker to make a NEW mod.ff and leaves both in ModDir.
# auto_publish.ps1 runs it through -BuildCommand, e.g.
#   -BuildCommand 'powershell -ExecutionPolicy Bypass -File F:\BeforeTheDawn-ReVamped\tools\deploy\windows\build_mod.ps1'
# Manual run (builds into the clone, nothing is published, live Mods\btd_revamped is not touched):
#   powershell -ExecutionPolicy Bypass -File tools\deploy\windows\build_mod.ps1 -ModDir F:\BeforeTheDawn-ReVamped
#
# Environment BTD_REPO_DIR / BTD_MOD_DIR (set by auto_publish.ps1) override the parameters.
#
# What it does, in this order:
#  1. z_btd.iwd in ModDir: every *.gsc under <RepoDir>\sourcecode replaces (or adds) the entry with the same
#     path inside the iwd. GSC is loaded from this iwd at runtime; mod.ff only holds a few rawfiles.
#  2. linker_pc.exe -language english -compress -cleanup mod, run from <GameDir>\bin (relative paths), with
#     stdin closed so it can never wait for a key. It uses <GameDir>\zone_source\mod.csv as it is (the file that
#     works on this PC, not the repository's mod.csv: that one lists .gsc2 dummies the linker cannot load).
#  3. zone\english\mod.ff is copied to ModDir\mod.ff.
# The linker prints many harmless "ERROR: failed loading ..." lines; only a missing/old mod.ff counts as failure.
# Exit code 0 = ok, 1 = failed (message on stderr).
param(
    [string]$RepoDir = 'F:\BeforeTheDawn-ReVamped',
    [string]$ModDir = '',
    [string]$GameDir = 'F:\Program Files (x86)\Activision\Call of Duty 4 - Modern Warfare',
    [int]$LinkerTimeoutMinutes = 20
)
$ErrorActionPreference = 'Stop'
if ($env:BTD_REPO_DIR) { $RepoDir = $env:BTD_REPO_DIR }
if ($env:BTD_MOD_DIR) { $ModDir = $env:BTD_MOD_DIR }
if (-not $ModDir) { $ModDir = $RepoDir }

function Fail($m) { [Console]::Error.WriteLine("build_mod: $m"); exit 1 }

try {
    $src = Join-Path $RepoDir 'sourcecode'
    $iwd = Join-Path $ModDir 'z_btd.iwd'
    $linker = Join-Path $GameDir 'bin\linker_pc.exe'
    $zoneFf = Join-Path $GameDir 'zone\english\mod.ff'
    foreach ($p in $src, $iwd, $linker, (Join-Path $GameDir 'zone_source\mod.csv')) { if (-not (Test-Path $p)) { Fail "not found: $p" } }

    # 1. scripts into z_btd.iwd (work on a copy, swap it in only when it is complete)
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    $tmp = "$iwd.building"
    Copy-Item $iwd $tmp -Force
    $zip = [IO.Compression.ZipFile]::Open($tmp, 'Update')
    $sha = [Security.Cryptography.SHA256]::Create()
    $changed = 0
    try {
        $root = (Resolve-Path $src).Path
        foreach ($f in Get-ChildItem $src -Recurse -Filter *.gsc) {
            $name = $f.FullName.Substring($root.Length + 1).Replace('\', '/')
            $bytes = [IO.File]::ReadAllBytes($f.FullName)
            $entry = $zip.GetEntry($name)
            if ($entry) {
                $ms = New-Object IO.MemoryStream; $s = $entry.Open(); $s.CopyTo($ms); $s.Close()
                if ([BitConverter]::ToString($sha.ComputeHash($ms.ToArray())) -eq [BitConverter]::ToString($sha.ComputeHash($bytes))) { continue }
                $entry.Delete()
            }
            $e = $zip.CreateEntry($name, 'Optimal'); $w = $e.Open(); $w.Write($bytes, 0, $bytes.Length); $w.Close()
            $changed++
        }
    } finally { $zip.Dispose() }
    Move-Item $tmp $iwd -Force
    Write-Host "z_btd.iwd: $changed script(s) updated."

    # 2. linker
    $started = Get-Date
    $empty = Join-Path ([IO.Path]::GetTempPath()) 'btd-empty-stdin.txt'
    '' | Set-Content $empty
    $out = Join-Path ([IO.Path]::GetTempPath()) 'btd-linker-out.txt'
    $err = Join-Path ([IO.Path]::GetTempPath()) 'btd-linker-err.txt'
    $p = Start-Process -FilePath $linker -ArgumentList '-language', 'english', '-compress', '-cleanup', 'mod' `
        -WorkingDirectory (Join-Path $GameDir 'bin') -RedirectStandardInput $empty -RedirectStandardOutput $out `
        -RedirectStandardError $err -PassThru -NoNewWindow
    if (-not $p.WaitForExit($LinkerTimeoutMinutes * 60000)) { $p.Kill(); Fail "linker did not finish in $LinkerTimeoutMinutes min" }
    Write-Host ((Get-Content $out -Tail 1) -join '')
    if (-not (Test-Path $zoneFf) -or (Get-Item $zoneFf).LastWriteTime -lt $started) { Fail "linker did not write a new $zoneFf (log: $out)" }

    # 3. result into ModDir
    Copy-Item $zoneFf (Join-Path $ModDir 'mod.ff') -Force
    Write-Host ("mod.ff ready: {0:N0} bytes in {1}" -f (Get-Item (Join-Path $ModDir 'mod.ff')).Length, $ModDir)
    exit 0
} catch {
    Fail "$_"
}
