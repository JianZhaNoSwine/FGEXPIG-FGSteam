# Build the FGSteam Windows installer from the latest release output.
# Requires NSIS. The installer uses the same icon as the app and embeds the
# internal version from ../VERSION (stamped with the build timestamp by
# build_windows.ps1). The versioned copy name uses that same timestamp.
# Display version is derived from the date: V4.YYM.MDD (261206 -> V4.261.206).
param(
    [string]$DisplayVersion = ''
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$version = (Get-Content -LiteralPath (Join-Path $root 'VERSION') -Raw).Trim()
if ([string]::IsNullOrWhiteSpace($DisplayVersion)) {
    if ($version -match '^\d{14}$') {
        $DisplayVersion = 'FGSteam V4.' + $version.Substring(2, 3) + '.' + $version.Substring(5, 3)
    } else {
        throw "Unexpected internal version format: $version"
    }
}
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

# Supabase Storage free tier caps a single object at 50 MB. Split the installer
# into two roughly equal parts so both can be uploaded as public objects;
# the client downloads both parts and concatenates them before installing.
$part1 = Join-Path $outDir 'latest.part1'
$part2 = Join-Path $outDir 'latest.part2'
$input = [System.IO.File]::OpenRead($latest)
try {
    $half = [long][math]::Floor($input.Length / 2)
    $buffer = New-Object byte[] 1048576
    $out1 = [System.IO.File]::Create($part1)
    $out2 = [System.IO.File]::Create($part2)
    try {
        $position = [long]0
        while (($read = $input.Read($buffer, 0, $buffer.Length)) -gt 0) {
            if ($position -lt $half) {
                $take = [int][math]::Min($read, $half - $position)
                $out1.Write($buffer, 0, $take)
                if ($take -lt $read) {
                    $out2.Write($buffer, $take, $read - $take)
                }
            } else {
                $out2.Write($buffer, 0, $read)
            }
            $position += $read
        }
    } finally {
        $out1.Dispose()
        $out2.Dispose()
    }
} finally {
    $input.Dispose()
}
Write-Host ("Split parts: {0} ({1:N0} bytes) + {2} ({3:N0} bytes)" -f `
    $part1, (Get-Item -LiteralPath $part1).Length, `
    $part2, (Get-Item -LiteralPath $part2).Length)
