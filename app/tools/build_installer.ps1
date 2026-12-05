# Build the FGSteam Windows installer from the latest release output.
# Requires NSIS. The installer uses the same icon as the app and embeds the
# internal version from ../VERSION.
param(
    [string]$DisplayVersion = 'FGSteam V4.261.205'
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$version = (Get-Content -LiteralPath (Join-Path $root 'VERSION') -Raw).Trim()
$source = Join-Path $root 'dev\build\windows\x64\runner\Release'
$outDir = Join-Path $root 'dev\installer'
$latest = Join-Path $outDir 'latest.exe'
$versioned = Join-Path $outDir ("FGSteam-Setup-$version.exe")
$makensis = 'C:\Program Files (x86)\NSIS\Bin\makensis.exe'

if (-not (Test-Path -LiteralPath $source)) { throw "Missing release output: $source" }
New-Item -ItemType Directory -Force -Path $outDir | Out-Null

Write-Host "=== Building installer $DisplayVersion / $version ==="
& $makensis `
    "/DAPP_VERSION=$DisplayVersion" `
    "/DAPP_INTERNAL=$version" `
    "/DSOURCE_DIR=$source" `
    "/DOUTPUT_FILE=$latest" `
    (Join-Path $PSScriptRoot 'installer.iss')
if ($LASTEXITCODE -ne 0) { throw "makensis failed with exit code $LASTEXITCODE" }

Copy-Item -LiteralPath $latest -Destination $versioned -Force
Write-Host "Installer: $latest"
Write-Host "Versioned copy: $versioned"
