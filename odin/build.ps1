# =============================================================================
# build.ps1 -- compile the Odin binding's examples and tests.
# Artefacts: <temp>\lf\odin\{bridge,build,tmp,logs}. Never writes to repo.
# Usage: .\build.ps1 [-What all|examples|tests] [-Clean] [-OdinPath ..] [-BinaryDir ..]
# =============================================================================
param(
    [ValidateSet('all', 'examples', 'tests')]
    [string]$What = 'all',
    [switch]$Clean,
    [string]$OdinPath,
    [string]$BinaryDir
)

. (Join-Path $PSScriptRoot '_lf_env.ps1')

Write-LfHeader 'LingoFuse / Odin binding -- build'

if ($Clean) {
    Stop-LfDemoProcesses
    if (Test-Path -LiteralPath $LfTempRoot) { Remove-Item -LiteralPath $LfTempRoot -Recurse -Force -ErrorAction SilentlyContinue }
}
Initialize-LfTempDirs

$odin = Resolve-LfOdin -OdinPath $OdinPath
if (-not $odin) { Write-LfFail 'odin.exe not found; run check_env.ps1'; exit 1 }
Write-LfInfo "odin: $odin"

$rt = Resolve-LfRuntimeDir -BinaryDir $BinaryDir
if (-not $rt) { Write-LfFail "$LfDllName not found; set -BinaryDir or `$env:LF_RUNTIME"; exit 1 }
Write-LfInfo "runtime: $rt"

Write-LfInfo 'compiling lf_bridge static library'
if ((Build-LfOdinBridge) -ne 0) { exit 1 }
Write-LfOk "bridge built: $(Join-Path $LfBrDir 'lf_bridge.lib')"

$targets = @()
if ($What -eq 'all' -or $What -eq 'examples') {
    $targets += @(
        @{ Name = 'cross_service'; Src = 'examples\cross_service.odin' },
        @{ Name = 'cross_node';    Src = 'examples\cross_node.odin' },
        @{ Name = 'cross_call';    Src = 'examples\cross_call.odin' }
    )
}
if ($What -eq 'all' -or $What -eq 'tests') {
    $targets += @(@{ Name = 'test_unit'; Src = 'tests\test_unit.odin' })
}

$failed = @()
foreach ($t in $targets) {
    $out = Join-Path $LfBuildDir ($t.Name + '.exe')
    Write-Host ''
    Write-LfInfo "compiling $($t.Name)"
    $rc = Build-LfOdinTarget -OdinExe $odin -Source $t.Src -OutExe $out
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