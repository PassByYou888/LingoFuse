# =============================================================================
# build.ps1 -- compile the V binding's examples and tests.
#
# BUILD ONLY. Every artefact lands under <temp>\lf\v:
#   build\  executables + runtime DLL copies
#   tmp\    V compiler scratch (TMP/TEMP redirected here)
#   logs\   compiler output
#
# Usage:
#   .\build.ps1                 # everything
#   .\build.ps1 -What tests     # only test_unit
#   .\build.ps1 -What examples  # only the three cross demos
#   .\build.ps1 -Release        # pass -prod to V
#   .\build.ps1 -Clean          # wipe <temp>\lf\v first
# =============================================================================
param(
    [ValidateSet('all', 'examples', 'tests')]
    [string]$What = 'all',
    [switch]$Release,
    [switch]$Clean,
    [string]$VPath,
    [string]$BinaryDir
)

. (Join-Path $PSScriptRoot '_lf_env.ps1')

Write-LfHeader 'LingoFuse / V binding -- build'

if ($Clean) {
    Stop-LfDemoProcesses
    if (Test-Path -LiteralPath $LfTempRoot) { Remove-Item -LiteralPath $LfTempRoot -Recurse -Force -ErrorAction SilentlyContinue }
}
Initialize-LfTempDirs

$v = Resolve-LfV -VPath $VPath
if (-not $v) { Write-LfFail 'v.exe not found; run check_env.ps1'; exit 1 }
Write-LfInfo "v: $v"

$rt = Resolve-LfRuntimeDir -BinaryDir $BinaryDir
if (-not $rt) { Write-LfFail "$LfDllName not found; set -BinaryDir or `$env:LF_RUNTIME"; exit 1 }
Write-LfInfo "runtime: $rt"

$targets = @()
if ($What -eq 'all' -or $What -eq 'examples') {
    $targets += @(
        @{ Name = 'cross_service'; Src = 'examples\cross_service.v' },
        @{ Name = 'cross_node';    Src = 'examples\cross_node.v' },
        @{ Name = 'cross_call';    Src = 'examples\cross_call.v' }
    )
}
if ($What -eq 'all' -or $What -eq 'tests') {
    $targets += @(@{ Name = 'test_unit'; Src = 'tests\test_unit.v' })
}

$failed = @()
foreach ($t in $targets) {
    $out = Join-Path $LfBuildDir ($t.Name + '.exe')
    Write-Host ''
    Write-LfInfo "compiling $($t.Name)"
    $rc = Build-LfVTarget -VExe $v -Source $t.Src -OutExe $out -Release:$Release
    if ($rc -ne 0 -or -not (Test-Path -LiteralPath $out)) {
        Write-LfFail "$($t.Name): compile failed (rc=$rc)"
        $failed += $t.Name
    } else {
        Write-LfOk ("$($t.Name).exe  {0:N0} bytes" -f (Get-Item -LiteralPath $out).Length)
    }
}

Copy-LfRuntime -RuntimeDir $rt
Write-LfOk "runtime DLLs copied to $LfBuildDir"

Write-LfHeader 'Build summary'
if ($failed.Count -eq 0) {
    Write-LfOk "$($targets.Count) target(s) built"
    exit 0
} else {
    Write-LfFail "$($failed.Count) target(s) failed: $($failed -join ', ')"
    exit 1
}