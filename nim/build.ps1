# =============================================================================
# build.ps1 -- compile the Nim binding's examples and tests.
#
# Responsibility: BUILD ONLY. Everything it produces lives under temp\:
#
#   temp\build\    executables + a copy of the runtime DLLs
#   temp\nimcache\ one cache directory per target (no cross-target mixing)
#
# It never touches src\, examples\ or tests\ and never installs anything.
#
# Usage:
#   .\build.ps1                    # release, everything
#   .\build.ps1 -Release:$false    # debug build (line info, no optimisations)
#   .\build.ps1 -What examples     # only the three cross demos
#   .\build.ps1 -What tests        # only the test programs
#   .\build.ps1 -Clean             # wipe temp\ first
# =============================================================================
param(
    [ValidateSet('all', 'examples', 'tests')]
    [string]$What = 'all',
    [bool]$Release = $true,
    [switch]$Clean,
    [string]$NimPath,
    [string]$BinaryDir
)

. (Join-Path $PSScriptRoot '_lf_env.ps1')

Write-LfHeader 'LingoFuse / Nim binding -- build'

if ($Clean) {
    Write-LfInfo 'cleaning temp\ first'
    if (Test-Path -LiteralPath $LfTempDir) {
        Get-ChildItem -LiteralPath $LfTempDir -Force | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    }
}
Initialize-LfTemp

$nim = Resolve-LfNim -NimPath $NimPath
if (-not $nim) {
    Write-LfFail 'nim.exe not found; run check_env.ps1 for details'
    exit 1
}
Write-LfInfo "nim: $nim"

$gccDir = Resolve-LfGcc -NimExe $nim
if (-not $gccDir) {
    Write-LfFail 'gcc.exe not found; the C backend cannot link'
    exit 1
}
Write-LfInfo "gcc: $gccDir"

$bin = Resolve-LfBinary -BinaryDir $BinaryDir
if (-not $bin) {
    Write-LfFail "$LfDllName not found; set -BinaryDir or `$env:LF_BINARY"
    exit 1
}
Write-LfInfo "runtime: $bin"

# The compiler needs gcc on PATH; the built executables need the DLLs next to
# them. Both are arranged here so test.ps1 can just run the binaries.
$env:PATH = "$gccDir;$env:PATH"

$targets = @()
if ($What -eq 'all' -or $What -eq 'examples') {
    $targets += @(
        @{ Name = 'cross_service'; Src = (Join-Path $LfExamples 'cross_service.nim') },
        @{ Name = 'cross_node';    Src = (Join-Path $LfExamples 'cross_node.nim') },
        @{ Name = 'cross_call';    Src = (Join-Path $LfExamples 'cross_call.nim') }
    )
}
if ($What -eq 'all' -or $What -eq 'tests') {
    $targets += @(
        @{ Name = 'test_sys';        Src = (Join-Path $LfTestsDir 'test_sys.nim') },
        @{ Name = 'test_datahandle'; Src = (Join-Path $LfTestsDir 'test_datahandle.nim') },
        @{ Name = 'test_io';         Src = (Join-Path $LfTestsDir 'test_io.nim') },
        @{ Name = 'test_errors';     Src = (Join-Path $LfTestsDir 'test_errors.nim') },
        @{ Name = 'test_localcall';  Src = (Join-Path $LfTestsDir 'test_localcall.nim') },
        @{ Name = 'test_e2e';        Src = (Join-Path $LfTestsDir 'test_e2e.nim') }
    )
}

$failed = @()
Push-Location $LfRoot
foreach ($t in $targets) {
    if (-not (Test-Path -LiteralPath $t.Src)) {
        Write-LfFail "$($t.Name): source missing ($($t.Src))"
        $failed += $t.Name
        continue
    }
    Write-Host ''
    Write-LfInfo "compiling $($t.Name)"
    $rc = Invoke-LfNim -NimExe $nim -SourceFile $t.Src -Release:$Release
    $exe = Join-Path $LfBuildDir ($t.Name + '.exe')
    if ($rc -ne 0 -or -not (Test-Path -LiteralPath $exe)) {
        Write-LfFail "$($t.Name): compile failed (rc=$rc)"
        $failed += $t.Name
    } else {
        $sz = (Get-Item -LiteralPath $exe).Length
        Write-LfOk ("$($t.Name).exe  {0:N0} bytes" -f $sz)
    }
}
Pop-Location

Write-Host ''
[void](Copy-LfRuntime -BinaryDir $bin -TargetDir $LfBuildDir)
Write-LfOk "runtime DLLs copied to $LfBuildDir"

Write-LfHeader 'Build summary'
if ($failed.Count -eq 0) {
    Write-LfOk "$($targets.Count) target(s) built"
    exit 0
} else {
    Write-LfFail "$($failed.Count) target(s) failed: $($failed -join ', ')"
    exit 1
}
