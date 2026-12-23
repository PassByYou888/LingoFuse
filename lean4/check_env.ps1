# =============================================================================
# check_env.ps1 -- diagnose the Lean 4 binding toolchain and runtime.
# Read-only with respect to the repo; scratch files go to <temp>\lf\lean4.
# =============================================================================
param([string]$LeanPath, [string]$BinaryDir)

. (Join-Path $PSScriptRoot '_lf_env.ps1')
$failures = 0

Write-LfHeader 'LingoFuse / Lean 4 binding -- environment check'

Write-Host ''
Write-Host '1) Lean toolchain' -ForegroundColor White
$leanBin = Resolve-LfLeanDir -LeanPath $LeanPath
$leanVer = $null
if (-not $leanBin) { Write-LfFail 'lean.exe not found (use -LeanPath, $env:LF_LEAN or PATH)'; $failures++ }
else {
    Write-LfOk "lean bin: $leanBin"
    foreach ($exe in 'lean.exe', 'leanc.exe') {
        if (Test-Path -LiteralPath (Join-Path $leanBin $exe)) { Write-LfInfo "  $exe present" } else { Write-LfFail "  $exe missing"; $failures++ }
    }
    $leanVer = (& (Join-Path $leanBin 'lean.exe') --version 2>&1 | Out-String).Trim()
    Write-LfInfo "  $leanVer"
}
$clang = Resolve-LfTool 'clang.exe'
if ($clang) { Write-LfOk "clang.exe: $clang" } else { Write-LfFail 'clang.exe not found (needed to build lf_bridge.dll)'; $failures++ }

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
Write-Host '3) bridge, shim, binding typecheck' -ForegroundColor White
if ($leanBin -and $rt) {
    if ((Build-LfLeanBridgeDll) -ne 0) { $failures++ } else { Write-LfOk 'lf_bridge.dll + lf_bridge.lib built' }
    if ((Build-LfLeanShim -LeanBin $leanBin) -ne 0) { $failures++ } else { Write-LfOk 'lf_shim.o built' }
    if ((Build-LfLeanBindingLib -LeanBin $leanBin) -ne 0) { $failures++ } else { Write-LfOk 'LingoFuse\Binding.lean typechecked' }
    Copy-LfRuntime -RuntimeDir $rt
} else { Write-LfWarn 'skipped: Lean toolchain or runtime missing' }

Write-Host ''
Write-Host '4) optional cross-language peers' -ForegroundColor White
$repo = Split-Path -Parent $LfRoot
foreach ($p in @('Binary\CrossService.exe','Binary\CrossNode.exe','Binary\CrossCall.exe','pascal\cross_demo\cross_service.exe','pascal\cross_demo\cross_node.exe','pascal\cross_demo\cross_call.exe','py\cross\cross_node.py')) {
    $full = Join-Path $repo $p
    if (Test-Path -LiteralPath $full) { Write-LfInfo "  $p : present" } else { Write-LfInfo "  $p : missing" }
}

Write-LfHeader 'Summary'
if ($failures -eq 0) { Write-LfOk 'environment ready'; exit 0 } else { Write-LfFail "$failures item(s) failed"; exit 1 }