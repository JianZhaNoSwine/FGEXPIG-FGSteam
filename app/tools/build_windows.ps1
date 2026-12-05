# FGSteam Windows build wrapper.
# Builds the Flutter Windows target and then permanently removes the build
# leftovers that the Flutter/Dart toolchain sends to the Recycle Bin.
# Only files whose ORIGINAL path is under the app build dir, the ephemeral
# cpp_client_wrapper dir, or engine.stamp are removed. Personal files are kept.
param(
    [Parameter(Mandatory = $false)]
    [ValidateSet('debug', 'release')]
    [string]$Mode = 'release',

    [Parameter(Mandatory = $false)]
    [switch]$SkipRecycleCleanup
)

$flutter = 'C:\src\flutter\bin\flutter.bat'
$appDir = 'C:\Users\Hachi\Documents\fgexpig\app'
$buildPrefixes = @('C:\Users\Hachi\Documents\fgexpig\app\build\', 'C:\Users\Hachi\Documents\fgexpig\app\dev\build\')
$ephemeralPrefixes = @('C:\Users\Hachi\Documents\fgexpig\app\windows\flutter\ephemeral\', 'C:\Users\Hachi\Documents\fgexpig\app\dev\windows\flutter\ephemeral\')
$stamp = 'C:\src\flutter\bin\cache\engine.stamp'

Write-Host "=== Building Windows $Mode ==="
Push-Location $appDir
try {
    & $flutter build windows "--$Mode"
    $buildExit = $LASTEXITCODE
} finally {
    Pop-Location
}

if (-not $SkipRecycleCleanup) {
    Write-Host "=== Permanently removing build leftovers from Recycle Bin ==="
    $dirs = Get-ChildItem -LiteralPath 'C:\$Recycle.Bin' -Force -ErrorAction SilentlyContinue
    $targets = @()
    foreach ($d in $dirs) {
        Get-ChildItem -LiteralPath $d.FullName -Force -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -like '$I*' } |
            ForEach-Object {
                $bytes = [System.IO.File]::ReadAllBytes($_.FullName)
                if ($bytes.Length -ge 28) {
                    $len = [BitConverter]::ToInt32($bytes, 24)
                    $orig = [System.Text.Encoding]::Unicode.GetString($bytes, 28, [Math]::Min($len * 2, $bytes.Length - 28))
                    if (($buildPrefixes | Where-Object { $orig.StartsWith($_) }) -or ($ephemeralPrefixes | Where-Object { $orig.StartsWith($_) }) -or $orig -eq $stamp) {
                        $targets += [PSCustomObject]@{
                            I = $_.FullName
                            R = (Join-Path $d.FullName ('$R' + $_.Name.Substring(2)))
                        }
                    }
                }
            }
    }

    $done = 0
    foreach ($t in $targets) {
        try {
            if (Test-Path -LiteralPath $t.R) { Remove-Item -LiteralPath $t.R -Recurse -Force -ErrorAction Stop }
            Remove-Item -LiteralPath $t.I -Force -ErrorAction Stop
            $done++
        } catch {
            Write-Host "WARN: failed to remove $($t.I): $($_.Exception.Message)"
        }
    }
    Write-Host "Permanently removed $done build-leftover recycle entries."
}
exit $buildExit
