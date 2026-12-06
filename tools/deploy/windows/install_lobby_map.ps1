# Installs the custom map mp_sbase (Sub Base, customapscod.com map id 648) for the safe zone (lobby).
# Usage (PowerShell), pass the downloaded zip and the Call of Duty 4 folder:
#   .\install_lobby_map.ps1 -Zip "$env:USERPROFILE\Downloads\mp_sbase.zip" -Cod4 "F:\Program Files (x86)\Activision\Call of Duty 4 - Modern Warfare"
# Nothing from the zip is run. Only mp_sbase.ff, mp_sbase.iwd and mp_sbase_load.ff are copied,
# anything else in the zip is ignored. Copies go to <Cod4>\usermaps\mp_sbase\ (and, with -Server,
# also to <Server>\usermaps\mp_sbase\ for the dedicated server folder).
param(
	[Parameter(Mandatory = $true)][string]$Zip,
	[Parameter(Mandatory = $true)][string]$Cod4,
	[string]$Server = ""
)
$ErrorActionPreference = "Stop"
$map = "mp_sbase"
$allowed = @("$map.ff", "$map.iwd", "${map}_load.ff")

Add-Type -AssemblyName System.IO.Compression.FileSystem
$tmp = Join-Path ([IO.Path]::GetTempPath()) ("btd_map_" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $tmp | Out-Null
try {
	$za = [IO.Compression.ZipFile]::OpenRead($Zip)
	$found = @{}
	foreach ($e in $za.Entries) {
		$name = [IO.Path]::GetFileName($e.FullName)
		if ($name -and ($allowed -contains $name) -and -not $found.ContainsKey($name)) {
			[IO.Compression.ZipFileExtensions]::ExtractToFile($e, (Join-Path $tmp $name))
			$found[$name] = $true
		} elseif ($name) {
			Write-Host "Skipped (not a map file): $($e.FullName)"
		}
	}
	$za.Dispose()
	foreach ($f in $allowed) {
		if (-not $found.ContainsKey($f)) { throw "Missing $f in the zip. Is this the right file?" }
	}
	$targets = @($Cod4)
	if ($Server) { $targets += $Server }
	foreach ($t in $targets) {
		$dest = Join-Path $t "usermaps\$map"
		New-Item -ItemType Directory -Force -Path $dest | Out-Null
		foreach ($f in $allowed) { Copy-Item (Join-Path $tmp $f) (Join-Path $dest $f) -Force }
		Write-Host "Installed to $dest"
	}
	Write-Host "Done. Start the safe zone with start_lobby.bat (map $map)."
} finally {
	Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
}
