# =============================================================================
# check_env.ps1 -- verify that this machine can build and run the V binding.
#
# DIAGNOSE ONLY: never modifies the repository, writes only under <temp>\lf\v.
# Checks:
#   1. V compiler (v.exe) and version
#   2. MSVC C toolchain reachable through `v -cc msvc`
#   3. LingoFuse runtime DLLs
#   4. Runtime probe: compile and run a tiny program through the binding
#   5. Optional cross-language peers (C++ / Pascal / Python)
# =============================================================================
param(
    [string]$VPath,
    [string]$BinaryDir
)

. (Join-Path $PSScriptRoot '_lf_env.ps1')
$failures = 0
$warnings = 0

Write-LfHeader 'LingoFuse / V binding -- environment check'

Write-Host ''
Write-Host '1) V compiler' -ForegroundColor White
$v = Resolve-LfV -VPath $VPath
if (-not $v) {
    Write-LfFail 'v.exe not found (set -VPath, $env:LF_V, or add it to PATH)'
    $failures++
} else {
    Write-LfOk "v.exe: $v"
    $ver = (& $v version 2>&1 | Select-Object -First 1)
    Write-LfInfo "$ver"
}

Write-Host ''
Write-Host '2) C toolchain (MSVC via v)' -ForegroundColor White
Initialize-LfTempDirs
if ($v) {
    $probeDir = Join-Path $LfTmpDir 'cc_probe'
    New-Item -ItemType Directory -Force -Path $probeDir | Out-Null
    $src = Join-Path $probeDir 'hello.v'
    $exe = Join-Path $probeDir 'hello.exe'
    Set-Content -LiteralPath $src -Encoding UTF8 -Value @'
module main
fn main() {
	println("cc-ok")
}
'@
    $oldTmp = $env:TMP; $oldTemp = $env:TEMP
    $env:TMP = $LfTmpDir; $env:TEMP = $LfTmpDir
    Push-Location $probeDir
    $out = & $v -cc msvc -o $exe $src 2>&1
    $code = $LASTEXITCODE
    Pop-Location
    $env:TMP = $oldTmp; $env:TEMP = $oldTemp
    if ($code -eq 0 -and (Test-Path -LiteralPath $exe)) {
        $run = (& $exe 2>&1 | Out-String).Trim()
        if ($run -match 'cc-ok') { Write-LfOk 'MSVC backend compiles and runs a test program' }
        else { Write-LfFail "compiled probe produced unexpected output: $run"; $failures++ }
    } else {
        Write-LfFail "MSVC backend failed to compile a test program (rc=$code)"
        if ($out) { $out | Select-Object -First 10 | ForEach-Object { Write-LfInfo "  $_" } }
        $failures++
    }
} else {
    Write-LfWarn 'skipped: V compiler missing'
    $warnings++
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
if ($v -and $rt) {
    $probe = Join-Path $LfTmpDir 'probe_project'
    if (Test-Path -LiteralPath $probe) { Remove-Item -LiteralPath $probe -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $probe | Out-Null
    Copy-Item -LiteralPath (Join-Path $LfRoot 'lingofuse') -Destination $probe -Recurse -Force
    Copy-Item -LiteralPath (Join-Path $LfRoot 'v.mod') -Destination $probe -Force
    $probeSrc = Join-Path $probe 'probe.v'
    @'
module main
import lingofuse
fn main() {
	if !lingofuse.load_runtime('') {
		eprintln('LOAD_FAILED ' + lingofuse.last_error())
		exit(1)
	}
	println('LOADED bridge=' + lingofuse.bridge_version())
	lingofuse.unload_runtime()
}
'@ | Set-Content -LiteralPath $probeSrc -Encoding UTF8
    $exe = Join-Path $probe 'probe.exe'
    $oldTmp = $env:TMP; $oldTemp = $env:TEMP; $oldRt = $env:LF_RUNTIME
    $env:TMP = $LfTmpDir; $env:TEMP = $LfTmpDir; $env:LF_RUNTIME = $rt
    Push-Location $probe
    $null = & $v -cc msvc -o $exe $probeSrc 2>&1
    $code = $LASTEXITCODE
    Pop-Location
    $env:TMP = $oldTmp; $env:TEMP = $oldTemp
    if ($code -eq 0 -and (Test-Path -LiteralPath $exe)) {
        # The probe loads by name, so put the runtime directory on PATH.
        $oldPath = $env:PATH
        $env:PATH = "$rt;$oldPath"
        $run = (& $exe 2>&1 | Out-String).Trim()
        $env:PATH = $oldPath
        $env:LF_RUNTIME = $oldRt
        Write-LfInfo ($run -replace "`r?`n", ' | ')
        if ($run -match 'LOADED bridge=') { Write-LfOk 'the binding loads LingoFuse64.dll and reports bridge version' }
        else { Write-LfFail 'runtime probe failed'; $failures++ }
    } else {
        Write-LfFail 'runtime probe failed to compile'
        $failures++
    }
} else {
    Write-LfWarn 'skipped: compiler or runtime missing'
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