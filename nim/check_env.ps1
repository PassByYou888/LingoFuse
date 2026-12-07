# =============================================================================
# check_env.ps1 -- verify that this machine can build and run the Nim binding.
#
# Responsibility: DIAGNOSE ONLY. It never builds, never writes outside temp\,
# and never changes the system. Run it first when something looks broken.
#
# Checks:
#   1. nim compiler     (version >= 2.0; the binding uses std/endians + ORC)
#   2. C backend        (gcc for Nim's default C backend)
#   3. runtime DLLs     (LingoFuse64.dll + z_ipc_64.dll + mimalloc64.dll)
#   4. runtime probe    (loads the DLL and calls one export)
#   5. optional peers   (C++/Python/Pascal cross demos, for the interop matrix)
#
# Exit code: 0 = ready, 1 = a required item is missing.
#
# Usage:
#   .\check_env.ps1
#   .\check_env.ps1 -NimPath C:\nim-2.2.6\bin\nim.exe -BinaryDir ..\Binary
# =============================================================================
param(
    [string]$NimPath,
    [string]$BinaryDir
)

. (Join-Path $PSScriptRoot '_lf_env.ps1')

$failures = 0
$warnings = 0

Write-LfHeader 'LingoFuse / Nim binding -- environment check'

# ---------------------------------------------------------------------------
# 1. Nim compiler
# ---------------------------------------------------------------------------
Write-Host ''
Write-Host '1) Nim compiler' -ForegroundColor White
$nim = Resolve-LfNim -NimPath $NimPath
$nimOk = $false
if (-not $nim) {
    Write-LfFail 'nim.exe not found (set -NimPath, $env:LF_NIM, or $env:NIM_HOME)'
    $failures++
} else {
    Write-LfOk "nim.exe: $nim"
    $ver = (& $nim --version 2>&1 | Select-Object -First 1)
    Write-LfInfo $ver
    if ($ver -match 'Version\s+(\d+)\.(\d+)') {
        $major = [int]$Matches[1]
        if ($major -ge 2) {
            $nimOk = $true
            Write-LfOk "compiler major version $major is supported (>= 2)"
        } else {
            Write-LfFail "compiler major version $major is too old (need >= 2 for ORC + std/endians)"
            $failures++
        }
    } else {
        Write-LfWarn 'could not parse the version string; continuing'
        $warnings++
        $nimOk = $true
    }
}

# ---------------------------------------------------------------------------
# 2. C backend
# ---------------------------------------------------------------------------
Write-Host ''
Write-Host '2) C backend (gcc)' -ForegroundColor White
$gccDir = Resolve-LfGcc -NimExe $nim
if (-not $gccDir) {
    Write-LfFail 'gcc.exe not found on PATH or in any known location'
    $failures++
} else {
    $gcc = Join-Path $gccDir 'gcc.exe'
    Write-LfOk "gcc: $gcc"
    $gv = (& $gcc --version 2>&1 | Select-Object -First 1)
    Write-LfInfo $gv
}

# ---------------------------------------------------------------------------
# 3. Runtime DLLs
# ---------------------------------------------------------------------------
Write-Host ''
Write-Host '3) LingoFuse runtime' -ForegroundColor White
$bin = Resolve-LfBinary -BinaryDir $BinaryDir
if (-not $bin) {
    Write-LfFail "$LfDllName not found (looked in -BinaryDir, `$env:LF_BINARY, <root>\Binary, <root>\nim)"
    $failures++
} else {
    Write-LfOk "runtime directory: $bin"
    foreach ($n in (@($LfDllName) + $LfAuxDlls)) {
        $p = Join-Path $bin $n
        if (Test-Path -LiteralPath $p) {
            $sz = (Get-Item -LiteralPath $p).Length
            Write-LfInfo ("  {0,-20} {1,10:N0} bytes" -f $n, $sz)
        } else {
            Write-LfFail "  missing dependency: $n"
            $failures++
        }
    }
}

# ---------------------------------------------------------------------------
# 4. Runtime probe -- the binding's own isLoaded() through a tiny program
# ---------------------------------------------------------------------------
Write-Host ''
Write-Host '4) runtime probe' -ForegroundColor White
if ($nim -and $nimOk -and $bin) {
    Initialize-LfTemp
    $probeSrc = Join-Path $LfTempDir 'probe_loaded.nim'
    $probeExe = Join-Path $LfBuildDir 'probe_loaded.exe'
    @'
import lingofuse
if isLoaded():
  echo "LOADED ", lfDllName
  quit(0)
else:
  echo "NOT_LOADED ", lfDllName
  quit(1)
'@ | Set-Content -LiteralPath $probeSrc -Encoding UTF8

    $oldPath = $env:PATH
    if ($gccDir) { $env:PATH = "$gccDir;$env:PATH" }
    Push-Location $LfRoot
    $rc = Invoke-LfNim -NimExe $nim -SourceFile $probeSrc
    Pop-Location
    $env:PATH = $oldPath

    if ($rc -ne 0) {
        Write-LfFail 'the probe program failed to compile'
        $failures++
    } else {
        [void](Copy-LfRuntime -BinaryDir $bin -TargetDir $LfBuildDir)
        $out = & $probeExe 2>&1
        $code = $LASTEXITCODE
        Write-LfInfo ($out -join ' ')
        if ($code -eq 0) {
            Write-LfOk 'the DLL loads and an export is callable'
        } else {
            Write-LfFail 'the DLL could not be loaded (wrong bitness? VC++ runtime missing?)'
            $failures++
        }
    }
} else {
    Write-LfWarn 'skipped: compiler or runtime is missing'
    $warnings++
}

# ---------------------------------------------------------------------------
# 5. Optional cross-language peers
# ---------------------------------------------------------------------------
Write-Host ''
Write-Host '5) optional cross-language peers (interop matrix)' -ForegroundColor White
$root = Split-Path -Parent $LfRoot
$peers = @(
    @{ Name = 'C++  '; Path = (Join-Path $root 'Binary\CrossNode.exe') },
    @{ Name = 'C++  '; Path = (Join-Path $root 'Binary\CrossCall.exe') },
    @{ Name = 'Pascal'; Path = (Join-Path $root 'pascal\cross_demo\cross_node.exe') },
    @{ Name = 'Pascal'; Path = (Join-Path $root 'pascal\cross_demo\cross_call.exe') }
)
$peerCount = 0
foreach ($p in $peers) {
    if (Test-Path -LiteralPath $p.Path) {
        Write-LfOk ("  {0} peer: {1}" -f $p.Name, (Split-Path -Leaf $p.Path))
        $peerCount++
    } else {
        Write-LfInfo ("  {0} peer missing: {1}" -f $p.Name, (Split-Path -Leaf $p.Path))
    }
}
$pyCmd = Get-Command python.exe -ErrorAction SilentlyContinue
if ($pyCmd -or $env:LF_PYTHON) {
    $pyPath = if ($env:LF_PYTHON) { $env:LF_PYTHON } else { $pyCmd.Source }
    Write-LfOk "  Python peer: $pyPath"
    $peerCount++
} else {
    Write-LfInfo '  Python peer missing (set $env:LF_PYTHON to override)'
}
if ($peerCount -eq 0) {
    Write-LfWarn 'no optional peers found: the Nim-only suite still runs, the interop matrix is skipped'
    $warnings++
} else {
    Write-LfInfo "$peerCount peer binary/binaries available for the interop matrix"
}

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
Write-LfHeader 'Summary'
if ($failures -eq 0) {
    Write-LfOk "environment ready ($warnings warning(s))"
    exit 0
} else {
    Write-LfFail "$failures required item(s) missing, $warnings warning(s)"
    exit 1
}
