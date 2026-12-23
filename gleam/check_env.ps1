# =============================================================================
# check_env.ps1 -- verify that this machine can build and run the Gleam binding.
#
# DIAGNOSE ONLY: never modifies the repository, writes only under <temp>\lf\gleam.
# Checks:
#   1. Gleam compiler (gleam.exe) and version
#   2. Erlang/OTP (erl.exe), erts include directory (erl_nif.h) and clang
#   3. LingoFuse runtime DLLs
#   4. Runtime probe: compile and run a tiny Gleam module through the NIF
#   5. Optional cross-language peers (C++ / Pascal / Python)
# =============================================================================
param(
    [string]$GleamPath,
    [string]$ErlPath,
    [string]$ClangPath,
    [string]$BinaryDir
)

. (Join-Path $PSScriptRoot '_lf_env.ps1')
$failures = 0
$warnings = 0

Write-LfHeader 'LingoFuse / Gleam binding -- environment check'

Write-Host ''
Write-Host '1) Gleam compiler' -ForegroundColor White
$gleam = Resolve-LfGleam -GleamPath $GleamPath
if (-not $gleam) {
    Write-LfFail 'gleam.exe not found (set -GleamPath, $env:LF_GLEAM, or add it to PATH)'
    $failures++
} else {
    Write-LfOk "gleam.exe: $gleam"
    $ver = (& $gleam --version 2>&1 | Select-Object -First 1)
    Write-LfInfo "$ver"
}

Write-Host ''
Write-Host '2) Erlang/OTP runtime + NIF headers + clang' -ForegroundColor White
$erl = Resolve-LfErl -ErlPath $ErlPath
if (-not $erl) {
    Write-LfFail 'erl.exe not found (set -ErlPath, $env:LF_ERL, or install Erlang/OTP)'
    $failures++
} else {
    Write-LfOk "erl.exe: $erl"
    $ertsVer = (& $erl -noshell -eval 'erlang:display({otp_release,erlang:system_info(otp_release),erts,erlang:system_info(version)}), halt().' 2>&1 | Out-String).Trim()
    Write-LfInfo $ertsVer
}
$ertsInc = Resolve-LfErtsInclude -ErlExe $erl
if (-not $ertsInc) {
    Write-LfFail 'erl_nif.h not found under the Erlang installation'
    $failures++
} else {
    Write-LfOk "nif include: $ertsInc"
}
$clang = Resolve-LfClang -ClangPath $ClangPath
if (-not $clang) {
    Write-LfFail 'clang.exe not found (set -ClangPath, $env:LF_CLANG, or install LLVM)'
    $failures++
} else {
    Write-LfOk "clang.exe: $clang"
    $cv = (& $clang --version 2>&1 | Select-Object -First 1)
    Write-LfInfo "$cv"
}

Write-Host ''
Write-Host '3) LingoFuse runtime DLLs' -ForegroundColor White
$rt = Resolve-LfRuntimeDir -BinaryDir $BinaryDir
if (-not $rt) {
    Write-LfFail "$LfDllName not found (set -BinaryDir or `$env:LF_RUNTIME)"
    $failures++
} else {
    Write-LfOk "runtime directory: $rt"
    foreach ($n in @($LfDllName) + $LfAuxDlls) {
        $p = Join-Path $rt $n
        if (Test-Path -LiteralPath $p) {
            Write-LfInfo ("  {0,-22} {1,10:N0} bytes" -f $n, (Get-Item -LiteralPath $p).Length)
        } else {
            Write-LfWarn "  optional/missing: $n"
        }
    }
    if (-not (Test-Path -LiteralPath (Join-Path $rt 'z_ipc_64.dll'))) {
        Write-LfFail 'z_ipc_64.dll is required by LingoFuse64.dll'
        $failures++
    }
}

Write-Host ''
Write-Host '4) runtime probe through the binding' -ForegroundColor White
if ($gleam -and $erl -and $ertsInc -and $clang -and $rt) {
    Initialize-LfTempDirs
    # Self-contained probe project under tmp\check_proj so this diagnostic
    # never disturbs the real staged build in tmp\proj.
    $probeProj = Join-Path $LfTmpDir 'check_proj'
    if (Test-Path -LiteralPath $probeProj) { Remove-Item -LiteralPath $probeProj -Recurse -Force -ErrorAction SilentlyContinue }
    $pSrc = Join-Path $probeProj 'src'
    New-Item -ItemType Directory -Path $pSrc -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $LfRoot 'gleam.toml') -Destination $probeProj -Force
    Copy-Item -Path (Join-Path $LfRoot 'src\*') -Destination $pSrc -Force
    $probeDll = Join-Path $probeProj 'lf_nif.dll'
    $probeSrc = Join-Path $pSrc 'probe.gleam'
    @'
import lingofuse

pub fn main() {
  case lingofuse.load_runtime(lingofuse.env("LF_RUNTIME", "")) {
    False -> {
      lingofuse.println("LOAD_FAILED " <> lingofuse.last_error())
      lingofuse.halt(1)
    }
    True -> {
      lingofuse.println("LOADED bridge=" <> lingofuse.bridge_version())
      lingofuse.unload_runtime()
    }
  }
}
'@ | Set-Content -LiteralPath $probeSrc -Encoding UTF8
    $nifOut = & $clang -shared -O2 -Wno-ignored-attributes -I $ertsInc -I $pSrc (Join-Path $pSrc 'lf_nif.c') (Join-Path $pSrc 'lf_bridge.c') -o $probeDll 2>&1
    $nifRc = $LASTEXITCODE
    $oldTmp = $env:TMP; $oldTemp = $env:TEMP
    $env:TMP = $LfTmpDir; $env:TEMP = $LfTmpDir
    Push-Location $probeProj
    $gOut = & $gleam build 2>&1
    $gRc = $LASTEXITCODE
    Pop-Location
    $env:TMP = $oldTmp; $env:TEMP = $oldTemp
    $probeEbin = Join-Path $probeProj 'build\dev\erlang\lingofuse\ebin'
    if ($nifRc -ne 0 -or $gRc -ne 0) {
        Write-LfFail "runtime probe failed to build (nif rc=$nifRc, gleam rc=$gRc)"
        if ($nifOut) { $nifOut | Select-Object -First 8 | ForEach-Object { Write-LfInfo "  $_" } }
        if ($gOut) { $gOut | Select-Object -First 12 | ForEach-Object { Write-LfInfo "  $_" } }
        $failures++
    } else {
        $oldRt = $env:LF_RUNTIME; $oldNif = $env:LF_NIF_DIR; $oldDump = $env:ERL_CRASH_DUMP
        $env:LF_RUNTIME = $rt
        $env:LF_NIF_DIR = $probeProj
        $env:ERL_CRASH_DUMP = Join-Path $LfLogDir 'probe_crash.dump'
        Push-Location $LfBuildDir
        $runOut = (& $erl -noshell -pa $probeEbin -s probe main -s init stop 2>&1 | Out-String)
        $runCode = $LASTEXITCODE
        Pop-Location
        if ($null -eq $oldRt) { Remove-Item Env:LF_RUNTIME -ErrorAction SilentlyContinue } else { $env:LF_RUNTIME = $oldRt }
        if ($null -eq $oldNif) { Remove-Item Env:LF_NIF_DIR -ErrorAction SilentlyContinue } else { $env:LF_NIF_DIR = $oldNif }
        if ($null -eq $oldDump) { Remove-Item Env:ERL_CRASH_DUMP -ErrorAction SilentlyContinue } else { $env:ERL_CRASH_DUMP = $oldDump }
        $run = ($runOut -replace "`r?`n", ' | ').Trim()
        Write-LfInfo $run
        if ($runCode -eq 0 -and $run -match 'LOADED bridge=') {
            Write-LfOk 'the binding loads LingoFuse64.dll and reports bridge version'
        } else {
            Write-LfFail 'runtime probe failed'
            $failures++
        }
    }
} else {
    Write-LfWarn 'skipped: compiler, Erlang, clang or runtime missing'
    $warnings++
}

Write-Host ''
Write-Host '5) optional cross-language peers' -ForegroundColor White
$repo = Split-Path -Parent $LfRoot
$peers = @(
    @{ Name = 'C++   service'; Path = (Join-Path $repo 'Binary\CrossService.exe') },
    @{ Name = 'C++   node';    Path = (Join-Path $repo 'Binary\CrossNode.exe') },
    @{ Name = 'C++   call';    Path = (Join-Path $repo 'Binary\CrossCall.exe') },
    @{ Name = 'Pascal service'; Path = (Join-Path $repo 'pascal\cross_demo\cross_service.exe') },
    @{ Name = 'Pascal node';   Path = (Join-Path $repo 'pascal\cross_demo\cross_node.exe') },
    @{ Name = 'Pascal call';   Path = (Join-Path $repo 'pascal\cross_demo\cross_call.exe') },
    @{ Name = 'Python node';   Path = (Join-Path $repo 'py\cross\cross_node.py') }
)
foreach ($p in $peers) {
    if (Test-Path -LiteralPath $p.Path) { Write-LfInfo "  $($p.Name): present" }
    else { Write-LfInfo "  $($p.Name): missing" }
}
$py = $env:LF_PYTHON; if (-not $py) { $c = Get-Command python.exe -ErrorAction SilentlyContinue; if ($c) { $py = $c.Source } }
if ($py) { Write-LfInfo "  Python interpreter: $py" } else { Write-LfWarn '  Python interpreter not found (set $env:LF_PYTHON)' }

Write-LfHeader 'Summary'
if ($failures -eq 0) {
    Write-LfOk "environment ready ($warnings warning(s))"
    exit 0
} else {
    Write-LfFail "$failures required item(s) missing, $warnings warning(s)"
    exit 1
}