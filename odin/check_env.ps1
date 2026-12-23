# =============================================================================
# check_env.ps1 -- diagnose the Odin binding toolchain and runtime.
# Read-only with respect to the repo; scratch files go to <temp>\lf\odin.
# =============================================================================
param([string]$OdinPath, [string]$BinaryDir)

. (Join-Path $PSScriptRoot '_lf_env.ps1')
$failures = 0

Write-LfHeader 'LingoFuse / Odin binding -- environment check'

Write-Host ''
Write-Host '1) Odin compiler and link tools' -ForegroundColor White
$odin = Resolve-LfOdin -OdinPath $OdinPath
if (-not $odin) { Write-LfFail 'odin.exe not found (use -OdinPath, $env:LF_ODIN or PATH)'; $failures++ }
else {
    Write-LfOk "odin.exe: $odin"
    $ver = (& $odin version 2>&1 | Out-String).Trim()
    Write-LfInfo $ver
    $clang = Resolve-LfTool 'clang.exe'
    $ar = Resolve-LfTool 'llvm-lib.exe'
    if ($clang) { Write-LfOk "clang.exe: $clang" } else { Write-LfFail 'clang.exe not found'; $failures++ }
    if ($ar) { Write-LfOk "llvm-lib.exe: $ar" } else { Write-LfFail 'llvm-lib.exe not found'; $failures++ }
}

Write-Host ''
Write-Host '2) LingoFuse runtime DLLs' -ForegroundColor White
$rt = Resolve-LfRuntimeDir -BinaryDir $BinaryDir
if (-not $rt) { Write-LfFail "$LfDllName not found (use -BinaryDir or `$env:LF_RUNTIME)"; $failures++ }
else {
    Write-LfOk "runtime directory: $rt"
    foreach ($n in @($LfDllName) + $LfAuxDlls) {
        $p = Join-Path $rt $n
        if (Test-Path -LiteralPath $p) { Write-LfInfo ("  {0,-22} {1,10:N0} bytes" -f $n, (Get-Item -LiteralPath $p).Length) }
        else { Write-LfWarn "  missing: $n" }
    }
    if (-not (Test-Path -LiteralPath (Join-Path $rt 'z_ipc_64.dll'))) { Write-LfFail 'z_ipc_64.dll is required by LingoFuse64.dll'; $failures++ }
}

Write-Host ''
Write-Host '3) bridge compile + runtime probe' -ForegroundColor White
if ($odin -and $rt) {
    if ((Build-LfOdinBridge) -ne 0) { $failures++ }
    else {
        Write-LfOk "bridge static library: $(Join-Path $LfBrDir 'lf_bridge.lib')"
        $probeDir = Join-Path $LfTempRoot 'probe'
        if (Test-Path -LiteralPath $probeDir) { Remove-Item -LiteralPath $probeDir -Recurse -Force }
        New-Item -ItemType Directory -Force -Path $probeDir | Out-Null
        Copy-Item -LiteralPath (Join-Path $LfRoot 'lingofuse') -Destination (Join-Path $probeDir 'lingofuse') -Recurse -Force
        @'
package main
import lf "lingofuse"
import "core:fmt"
import "core:os"
main :: proc() {
	if !lf.load_runtime("") {
		fmt.eprintln("LOAD_FAILED", lf.last_error())
		os.exit(1)
	}
	fmt.println("LOADED bridge=", lf.bridge_version())
	lf.unload_runtime()
}
'@ | Set-Content -LiteralPath (Join-Path $probeDir 'probe.odin') -Encoding UTF8
        $exe = Join-Path $probeDir 'probe.exe'
        $env:TMP = $LfTmpDir; $env:TEMP = $LfTmpDir
        Push-Location $probeDir
        $null = & $odin build (Join-Path $probeDir 'probe.odin') -file "-out:$exe" "-extra-linker-flags:/LIBPATH:$LfBrDir" 2>&1
        $code = $LASTEXITCODE
        Pop-Location
        if ($code -eq 0 -and (Test-Path -LiteralPath $exe)) {
            Copy-LfRuntime -RuntimeDir $rt
            $oldPath = $env:PATH
            $env:PATH = "$LfBuildDir;$oldPath"
            $run = (& $exe 2>&1 | Out-String).Trim()
            $env:PATH = $oldPath
            Write-LfInfo ($run -replace "`r?`n", ' | ')
            if ($run -match 'LOADED bridge=') { Write-LfOk 'the binding loads LingoFuse64.dll through the bridge' }
            else { Write-LfFail 'runtime probe failed'; $failures++ }
        } else { Write-LfFail 'runtime probe failed to compile'; $failures++ }
    }
} else { Write-LfWarn 'skipped: compiler or runtime missing' }

Write-Host ''
Write-Host '4) optional cross-language peers' -ForegroundColor White
$repo = Split-Path -Parent $LfRoot
foreach ($p in @('Binary\CrossService.exe','Binary\CrossNode.exe','Binary\CrossCall.exe','pascal\cross_demo\cross_service.exe','pascal\cross_demo\cross_node.exe','pascal\cross_demo\cross_call.exe','py\cross\cross_node.py')) {
    $full = Join-Path $repo $p
    if (Test-Path -LiteralPath $full) { Write-LfInfo "  $p : present" } else { Write-LfInfo "  $p : missing" }
}
$py = $env:LF_PYTHON; if (-not $py) { $c = Get-Command python.exe -ErrorAction SilentlyContinue; if ($c) { $py = $c.Source } }
if ($py) { Write-LfInfo "  Python interpreter: $py" } else { Write-LfWarn '  Python interpreter not found (set $env:LF_PYTHON)' }

Write-LfHeader 'Summary'
if ($failures -eq 0) { Write-LfOk 'environment ready'; exit 0 } else { Write-LfFail "$failures item(s) failed"; exit 1 }