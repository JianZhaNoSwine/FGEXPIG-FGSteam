# FGSteam Windows build wrapper.
# Release builds stamp the current timestamp as the internal version in both
# VERSION and lib/help/app_version.dart, so every build produces a distinct
# version and installer name. The changelog footer's Update field is stamped
# from the same moment as yyyy-MMdd-HHmm. Database records are maintained
# separately.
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

$ErrorActionPreference = 'Stop'

$flutter = 'C:\src\flutter\bin\flutter.bat'
$appDir = 'C:\Users\Hachi\Documents\fgexpig\app'
$buildPrefixes = @('C:\Users\Hachi\Documents\fgexpig\app\build\', 'C:\Users\Hachi\Documents\fgexpig\app\dev\build\')
$ephemeralPrefixes = @('C:\Users\Hachi\Documents\fgexpig\app\windows\flutter\ephemeral\', 'C:\Users\Hachi\Documents\fgexpig\app\dev\windows\flutter\ephemeral\')
$stamp = 'C:\src\flutter\bin\cache\engine.stamp'

if ($Mode -eq 'release') {
    $versionStamp = Get-Date -Format 'yyyyMMddHHmmss'
    # Update field derives from the same stamp: yyyy-MMdd-HHmm
    # e.g. 20261207123239 -> 2026-1207-1232
    $updateDate = '{0}-{1}{2}-{3}{4}' -f `
        $versionStamp.Substring(0, 4), $versionStamp.Substring(4, 2), `
        $versionStamp.Substring(6, 2), $versionStamp.Substring(8, 2), `
        $versionStamp.Substring(10, 2)
    $versionFile = Join-Path $appDir 'VERSION'
    $dartVersionFile = Join-Path $appDir 'lib\help\app_version.dart'
    $utf8NoBom = New-Object System.Text.UTF8Encoding -ArgumentList $false
    [System.IO.File]::WriteAllText($versionFile, $versionStamp, $utf8NoBom)
    $dart = [System.IO.File]::ReadAllText($dartVersionFile)
    $stamped = [regex]::Replace(
        $dart,
        "(static const String code = ')[0-9]{14}(';)",
        ('${1}' + $versionStamp + '${2}')
    )
    if ([string]::IsNullOrEmpty($stamped) -or $stamped -eq $dart) {
        throw "Unable to stamp AppVersion.code in $dartVersionFile"
    }
    $updateDatePattern = "(static const String updateDate = ')[^']*(';)"
    # 同一分钟内重复构建时，updateDate（分钟精度）与文件现值本就相同，
    # 替换前后一致是正常的；只要字段确实匹配到，就视为 stamp 成功。
    if (-not [regex]::IsMatch($stamped, $updateDatePattern)) {
        throw "Unable to stamp AppVersion.updateDate in $dartVersionFile"
    }
    $stamped = [regex]::Replace(
        $stamped,
        $updateDatePattern,
        ('${1}' + $updateDate + '${2}')
    )
    [System.IO.File]::WriteAllText($dartVersionFile, $stamped, $utf8NoBom)
    Write-Host "=== Stamped internal version $versionStamp / update date $updateDate ==="
}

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
