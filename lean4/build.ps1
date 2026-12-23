# =============================================================================
# build.ps1 -- compile the Lean 4 binding's examples and tests.
# Artefacts: <temp>\lf\lean4\{build,obj,lib,tmp,logs}. Never writes to repo.
# Usage: .\build.ps1 [-What all|examples|tests] [-Clean] [-LeanPath ..] [-BinaryDir ..]
# =============================================================================
param(
    [ValidateSet('all', 'examples', 'tests')]
    [string]$What = 'all',
    [switch]$Clean,
    [string]$LeanPath,
    [string]$BinaryDir
)

. (Join-Path $PSScriptRoot '_lf_env.ps1')

Write-LfHeader 'LingoFuse / Lean 4 binding -- build'
if ($Clean) {
    Stop-LfDemoProcesses
    if (Test-Path -LiteralPath $LfTempRoot) { Remove-Item -LiteralPath $LfTempRoot -Recurse -Force -ErrorAction SilentlyContinue }
}
Initialize-LfTempDirs

$leanBin = Resolve-LfLeanDir -LeanPath $LeanPath
if (-not $leanBin) { Write-LfFail 'lean.exe not found; run check_env.ps1'; exit 1 }
Write-LfInfo "lean bin: $leanBin"

$rt = Resolve-LfRuntimeDir -BinaryDir $BinaryDir
if (-not $rt) { Write-LfFail "$LfDllName not found; set -BinaryDir or `$env:LF_RUNTIME"; exit 1 }
Write-LfInfo "runtime: $rt"

Write-LfInfo 'building lf_bridge.dll + import lib'
if ((Build-LfLeanBridgeDll) -ne 0) { exit 1 }
Write-LfOk "bridge: $(Join-Path $LfBuildDir 'lf_bridge.dll')"
Write-LfInfo 'building Lean shim'
if ((Build-LfLeanShim -LeanBin $leanBin) -ne 0) { exit 1 }
Write-LfOk 'shim: lf_shim.o'
Write-LfInfo 'compiling Binding.lean (typecheck + olean + C)'
if ((Build-LfLeanBindingLib -LeanBin $leanBin) -ne 0) { exit 1 }
Write-LfOk 'Binding.lean compiled'

$targets = @()
if ($What -eq 'all' -or $What -eq 'examples') {
    $targets += @(
        @{ Name = 'cross_service'; Src = 'examples\cross_service.lean' },
        @{ Name = 'cross_node';    Src = 'examples\cross_node.lean' },
        @{ Name = 'cross_call';    Src = 'examples\cross_call.lean' }
    )
}
if ($What -eq 'all' -or $What -eq 'tests') {
    $targets += @(@{ Name = 'test_unit'; Src = 'tests\test_unit.lean' })
}

$failed = @()
foreach ($t in $targets) {
    $out = Join-Path $LfBuildDir ($t.Name + '.exe')
    Write-Host ''
    Write-LfInfo "compiling $($t.Name)"
    $rc = Build-LfLeanTarget -LeanBin $leanBin -Source $t.Src -OutExe $out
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
if ($failed.Count -eq 0) { Write-LfOk "$($targets.Count) target(s) built"; exit 0 }
else { Write-LfFail "$($failed.Count) target(s) failed: $($failed -join ', ')"; exit 1 }