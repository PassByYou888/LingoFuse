# =============================================================================
# build.ps1 -- compile the MoonBit binding's examples and tests.
#
# BUILD ONLY. Every artefact lands under <temp>\lf\moonbit:
#   proj\   copy of moon.mod + src (moon build writes _build here)
#   build\  test_unit.exe, cross_*.exe + runtime DLL copies
#   tmp\    compiler scratch (TMP/TEMP redirected here)
#   logs\   compiler output
#
# Usage:
#   .\build.ps1                 # everything
#   .\build.ps1 -What tests     # only test_unit
#   .\build.ps1 -What examples  # only the three cross demos
#   .\build.ps1 -Clean          # wipe <temp>\lf\moonbit first
# =============================================================================
param(
    [ValidateSet('all', 'examples', 'tests')]
    [string]$What = 'all',
    [switch]$Clean,
    [string]$MoonPath,
    [string]$BinaryDir
)

. (Join-Path $PSScriptRoot '_lf_env.ps1')

Write-LfHeader 'LingoFuse / MoonBit binding -- build'

if ($Clean) {
    Stop-LfDemoProcesses
    if (Test-Path -LiteralPath $LfTempRoot) { Remove-Item -LiteralPath $LfTempRoot -Recurse -Force -ErrorAction SilentlyContinue }
}
Initialize-LfTempDirs

$moon = Resolve-LfMoon -MoonPath $MoonPath
if (-not $moon) { Write-LfFail 'moon.exe not found; run check_env.ps1'; exit 1 }
$home2 = Resolve-LfMoonHome -MoonExe $moon
if (-not $home2) { Write-LfFail 'MOON_HOME not found; run check_env.ps1'; exit 1 }
Write-LfInfo "moon: $moon"
Write-LfInfo "MOON_HOME: $home2"

$rt = Resolve-LfRuntimeDir -BinaryDir $BinaryDir
if (-not $rt) { Write-LfFail "$LfDllName not found; set -BinaryDir or `$env:LF_RUNTIME"; exit 1 }
Write-LfInfo "runtime: $rt"

Copy-LfMoonProject
$rc = Build-LfMoonProject -MoonExe $moon -MoonHome $home2
if ($rc -ne 0) {
    Write-LfFail "moon build failed (rc=$rc); see $LfLogDir\moon_build.log"
    if (Test-Path -LiteralPath (Join-Path $LfLogDir 'moon_build.log')) {
        Get-Content -LiteralPath (Join-Path $LfLogDir 'moon_build.log') | Select-Object -Last 40 | ForEach-Object { Write-Host $_ }
    }
    exit 1
}
Write-LfOk 'moon build --target native succeeded'

Copy-LfMoonArtifacts
Copy-LfRuntime -RuntimeDir $rt

$names = @()
if ($What -eq 'all' -or $What -eq 'tests') { $names += 'test_unit' }
if ($What -eq 'all' -or $What -eq 'examples') { $names += @('cross_service', 'cross_node', 'cross_call') }
$missing = @()
foreach ($n in $names) {
    $p = Join-Path $LfBuildDir ($n + '.exe')
    if (Test-Path -LiteralPath $p) { Write-LfOk ("{0}.exe  {1:N0} bytes" -f $n, (Get-Item -LiteralPath $p).Length) }
    else { Write-LfFail "$n.exe missing after build"; $missing += $n }
}
Write-LfOk "runtime DLLs copied to $LfBuildDir"

Write-LfHeader 'Build summary'
if ($missing.Count -eq 0) {
    Write-LfOk "$($names.Count) target(s) built"
    exit 0
} else {
    Write-LfFail "$($missing.Count) target(s) missing: $($missing -join ', ')"
    exit 1
}