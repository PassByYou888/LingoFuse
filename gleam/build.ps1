# =============================================================================
# build.ps1 -- compile the Gleam binding's NIF and staged Gleam project.
#
# BUILD ONLY. Every artefact lands under <temp>\lf\gleam:
#   build\  runtime DLL copies (working directory for spawned peers)
#   tmp\    staged Gleam project + gleam build output
#   logs\   compiler output
#
# The repository is never written to: sources are copied into tmp\proj first.
#
# Usage:
#   .\build.ps1                 # everything
#   .\build.ps1 -What tests     # only the unit test module + library
#   .\build.ps1 -What examples  # only the three cross demos + library
#   .\build.ps1 -Clean          # wipe <temp>\lf\gleam first
# =============================================================================
param(
    [ValidateSet('all', 'examples', 'tests')]
    [string]$What = 'all',
    [switch]$Clean,
    [string]$GleamPath,
    [string]$ErlPath,
    [string]$ClangPath,
    [string]$BinaryDir
)

. (Join-Path $PSScriptRoot '_lf_env.ps1')

Write-LfHeader 'LingoFuse / Gleam binding -- build'

if ($Clean) {
    Stop-LfDemoProcesses
    if (Test-Path -LiteralPath $LfTempRoot) { Remove-Item -LiteralPath $LfTempRoot -Recurse -Force -ErrorAction SilentlyContinue }
}
Initialize-LfTempDirs

$gleam = Resolve-LfGleam -GleamPath $GleamPath
if (-not $gleam) { Write-LfFail 'gleam.exe not found; run check_env.ps1'; exit 1 }
Write-LfInfo "gleam: $gleam"

$erl = Resolve-LfErl -ErlPath $ErlPath
if (-not $erl) { Write-LfFail 'erl.exe not found; run check_env.ps1'; exit 1 }
Write-LfInfo "erl:   $erl"

$ertsInc = Resolve-LfErtsInclude -ErlExe $erl
if (-not $ertsInc) { Write-LfFail 'erl_nif.h not found under the Erlang installation'; exit 1 }
Write-LfInfo "nif include: $ertsInc"

$clang = Resolve-LfClang -ClangPath $ClangPath
if (-not $clang) { Write-LfFail 'clang.exe not found; run check_env.ps1'; exit 1 }
Write-LfInfo "clang: $clang"

$rt = Resolve-LfRuntimeDir -BinaryDir $BinaryDir
if (-not $rt) { Write-LfFail "$LfDllName not found; set -BinaryDir or `$env:LF_RUNTIME"; exit 1 }
Write-LfInfo "runtime: $rt"

Write-Host ''
Write-LfInfo 'staging project into tmp\proj'
Copy-LfGleamProject -NoExamples:($What -eq 'tests') -NoTests:($What -eq 'examples')

Write-Host ''
Write-LfInfo 'building NIF lf_nif.dll'
$nifRc = Build-LfGleamNif -Clang $clang -ErtsInclude $ertsInc
$nifDll = $LfNifDll
if ($nifRc -ne 0 -or -not (Test-Path -LiteralPath $nifDll)) {
    Write-LfFail "lf_nif.dll: compile failed (rc=$nifRc); see $LfLogDir\nif.build.log"
    exit 1
}
Write-LfOk ("lf_nif.dll  {0:N0} bytes" -f (Get-Item -LiteralPath $nifDll).Length)

Write-Host ''
Write-LfInfo 'building Gleam modules'
$gRc = Invoke-LfGleamBuild -GleamExe $gleam
if ($gRc -ne 0) {
    Write-LfFail "gleam build failed (rc=$gRc); see $LfLogDir\gleam.build.log"
    Get-Content -LiteralPath (Join-Path $LfLogDir 'gleam.build.log') -ErrorAction SilentlyContinue | Select-Object -First 40 | ForEach-Object { Write-LfInfo "  $_" }
    exit 1
}

$wanted = @('lingofuse', 'lf_nif')
if ($What -eq 'all' -or $What -eq 'examples') { $wanted += @('cross_service', 'cross_node', 'cross_call') }
if ($What -eq 'all' -or $What -eq 'tests') { $wanted += @('test_unit') }
$failed = @()
foreach ($m in $wanted) {
    $beam = Join-Path $LfEbinDir ($m + '.beam')
    if (Test-Path -LiteralPath $beam) {
        Write-LfOk ("{0}.beam  {1:N0} bytes" -f $m, (Get-Item -LiteralPath $beam).Length)
    } else {
        Write-LfFail "$m.beam missing"
        $failed += $m
    }
}

Copy-LfRuntime -RuntimeDir $rt
Write-LfOk "runtime DLLs copied to $LfBuildDir"

Write-LfHeader 'Build summary'
if ($failed.Count -eq 0) {
    Write-LfOk "$($wanted.Count) module(s) built"
    exit 0
} else {
    Write-LfFail "$($failed.Count) module(s) failed: $($failed -join ', ')"
    exit 1
}