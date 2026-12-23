# =============================================================================
# _lf_env.ps1 -- shared helpers for the Lean 4 LingoFuse binding scripts.
# Dot-source only. All build output lives under <temp>\lf\lean4.
#
# Build model (no lake, no files written into the repo):
#   1. clang (MSVC target) builds LingoFuse\lf_bridge.c into lf_bridge.dll +
#      lf_bridge.lib (exported lfx_* API).
#   2. The Lean toolchain's leanc compiles LingoFuse\lf_shim.c (-DLF_BRIDGE_DLL)
#      against lean.h into lf_shim.o.
#   3. lean compiles LingoFuse\Binding.lean once to Binding.olean (import path
#      for examples) and Binding.c; each example/test is compiled to C and
#      linked with leanc against Binding.c + lf_shim.o + lf_bridge.lib.
# =============================================================================
$ErrorActionPreference = 'Continue'

$script:LfRoot     = $PSScriptRoot
$script:LfTempRoot = if ($env:LF_TEMP_ROOT) { $env:LF_TEMP_ROOT } else { Join-Path ([System.IO.Path]::GetTempPath()) 'lf\lean4' }
$script:LfBuildDir = Join-Path $LfTempRoot 'build'
$script:LfTmpDir   = Join-Path $LfTempRoot 'tmp'
$script:LfLogDir   = Join-Path $LfTempRoot 'logs'
$script:LfObjDir   = Join-Path $LfTempRoot 'obj'
$script:LfLibDir   = Join-Path $LfTempRoot 'lib'
$script:LfDllName  = 'LingoFuse64.dll'
$script:LfAuxDlls  = @('z_ipc_64.dll', 'mimalloc64.dll', 'mimalloc-redirect.dll')

function Write-LfHeader { param([string]$Text) Write-Host ''; Write-Host ('=' * 72) -ForegroundColor DarkCyan; Write-Host "  $Text" -ForegroundColor Cyan; Write-Host ('=' * 72) -ForegroundColor DarkCyan }
function Write-LfOk   { param([string]$T) Write-Host "[ OK ] $T" -ForegroundColor Green }
function Write-LfFail { param([string]$T) Write-Host "[FAIL] $T" -ForegroundColor Red }
function Write-LfInfo { param([string]$T) Write-Host "[INFO] $T" -ForegroundColor Gray }
function Write-LfWarn { param([string]$T) Write-Host "[WARN] $T" -ForegroundColor Yellow }

function Initialize-LfTempDirs {
    foreach ($d in @($LfTempRoot, $LfBuildDir, $LfTmpDir, $LfLogDir, $LfObjDir, (Join-Path $LfLibDir 'LingoFuse'))) {
        if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    }
}

function Resolve-LfLeanDir {
    param([string]$LeanPath)
    $cands = @()
    if ($LeanPath) { $cands += $LeanPath; $cands += (Join-Path $LeanPath 'bin') }
    if ($env:LF_LEAN) { $cands += $env:LF_LEAN; $cands += (Join-Path $env:LF_LEAN 'bin') }
    $c = Get-Command lean.exe -ErrorAction SilentlyContinue
    if ($c) { $cands += (Split-Path -Parent $c.Source) }
    foreach ($d in $cands) {
        if ($d -and (Test-Path -LiteralPath (Join-Path $d 'lean.exe') -PathType Leaf)) { return (Resolve-Path -LiteralPath $d).Path }
    }
    return $null
}

function Resolve-LfTool([string]$Name) {
    $cmd = Get-Command $Name -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $p = Join-Path $env:ProgramFiles 'LLVM\bin' ($Name + '.exe')
    if (Test-Path -LiteralPath $p) { return $p }
    return $null
}

function Resolve-LfRuntimeDir {
    param([string]$BinaryDir)
    $cands = @()
    if ($BinaryDir) { $cands += $BinaryDir }
    if ($env:LF_RUNTIME) { $cands += $env:LF_RUNTIME }
    $cands += (Join-Path (Split-Path -Parent $LfRoot) 'Binary')
    foreach ($c in $cands) {
        if ($c -and (Test-Path -LiteralPath (Join-Path $c $LfDllName) -PathType Leaf)) { return (Resolve-Path -LiteralPath $c).Path }
    }
    return $null
}

function Copy-LfRuntime {
    param([string]$RuntimeDir)
    foreach ($n in @($LfDllName) + $LfAuxDlls) {
        $src = Join-Path $RuntimeDir $n
        if (Test-Path -LiteralPath $src) { Copy-Item -LiteralPath $src -Destination $LfBuildDir -Force }
    }
}

# Step 1: bridge DLL + import library.
function Build-LfLeanBridgeDll {
    Initialize-LfTempDirs
    $clang = Resolve-LfTool 'clang.exe'
    if (-not $clang) { Write-LfFail 'clang.exe not found (install LLVM or add to PATH)'; return 1 }
    $pkg = Join-Path $LfRoot 'LingoFuse'
    $out = & $clang --target=x86_64-pc-windows-msvc -shared -O2 -DLF_BRIDGE_BUILD -I $pkg (Join-Path $pkg 'lf_bridge.c') -o (Join-Path $LfBuildDir 'lf_bridge.dll') "-Wl,/IMPLIB:$(Join-Path $LfBuildDir 'lf_bridge.lib')" 2>&1
    if ($LASTEXITCODE -ne 0) { Write-LfFail 'bridge DLL build failed'; if ($out) { $out | Select-Object -First 15 | ForEach-Object { Write-LfInfo $_ } }; return 1 }
    return 0
}

# Step 2: Lean shim object (gnu clang via leanc, dllimport against the bridge).
function Build-LfLeanShim {
    param([string]$LeanBin)
    Initialize-LfTempDirs
    $leanc = Join-Path $LeanBin 'leanc.exe'
    $inc = Join-Path (Split-Path -Parent $LeanBin) 'include'
    $pkg = Join-Path $LfRoot 'LingoFuse'
    $out = & $leanc -O2 -DLF_BRIDGE_DLL "-I$inc" "-I$pkg" -c (Join-Path $pkg 'lf_shim.c') -o (Join-Path $LfObjDir 'lf_shim.o') 2>&1
    if ($LASTEXITCODE -ne 0) { Write-LfFail 'shim build failed'; if ($out) { $out | Select-Object -First 15 | ForEach-Object { Write-LfInfo $_ } }; return 1 }
    return 0
}

# Step 3: compile Binding.lean to olean + C (once per build).
function Build-LfLeanBindingLib {
    param([string]$LeanBin)
    Initialize-LfTempDirs
    $env:PATH = "$LeanBin;$env:PATH"
    $env:TMP = $LfTmpDir; $env:TEMP = $LfTmpDir
    $lean = Join-Path $LeanBin 'lean.exe'
    $pkg = Join-Path $LfRoot 'LingoFuse'
    Push-Location $LfRoot
    try {
        $o1 = & $lean "-o$(Join-Path $LfLibDir 'LingoFuse\Binding.olean')" (Join-Path $pkg 'Binding.lean') 2>&1
        if ($LASTEXITCODE -ne 0) { Write-LfFail 'Binding.lean failed to typecheck'; if ($o1) { $o1 | Select-Object -First 20 | ForEach-Object { Write-LfInfo $_ } }; return 1 }
        $o2 = & $lean "--c=$(Join-Path $LfObjDir 'Binding.c')" (Join-Path $pkg 'Binding.lean') 2>&1
        if ($LASTEXITCODE -ne 0) { Write-LfFail 'Binding.lean failed to emit C'; if ($o2) { $o2 | Select-Object -First 20 | ForEach-Object { Write-LfInfo $_ } }; return 1 }
    } finally { Pop-Location }
    return 0
}

# Step 4: compile one Lean source (examples or tests) to exe.
function Build-LfLeanTarget {
    param([string]$LeanBin, [string]$Source, [string]$OutExe)
    Initialize-LfTempDirs
    $env:PATH = "$LeanBin;$env:PATH"
    $env:TMP = $LfTmpDir; $env:TEMP = $LfTmpDir
    $env:LEAN_PATH = $LfLibDir
    $lean = Join-Path $LeanBin 'lean.exe'
    $leanc = Join-Path $LeanBin 'leanc.exe'
    $name = [IO.Path]::GetFileNameWithoutExtension($OutExe)
    $cFile = Join-Path $LfObjDir ($name + '.c')
    $log = Join-Path $LfLogDir ($name + '.build.log')
    Push-Location $LfRoot
    try {
        $o1 = & $lean "--c=$cFile" (Join-Path $LfRoot $Source) 2>&1
        if ($LASTEXITCODE -ne 0) { if ($o1) { $o1 | Set-Content -LiteralPath $log -Encoding UTF8 }; return 1 }
        $o2 = & $leanc -O2 $cFile (Join-Path $LfObjDir 'Binding.c') (Join-Path $LfObjDir 'lf_shim.o') (Join-Path $LfBuildDir 'lf_bridge.lib') -o $OutExe 2>&1
        if ($LASTEXITCODE -ne 0) { if ($o2) { $o2 | Set-Content -LiteralPath $log -Encoding UTF8 }; return 1 }
        return 0
    } finally { Pop-Location }
}

function Start-LfPeer {
    param([string]$FileName, [string]$Arguments = '', [string]$WorkingDirectory = '', [hashtable]$EnvVars = @{})
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $FileName
    $psi.Arguments = $Arguments
    if ($WorkingDirectory) { $psi.WorkingDirectory = $WorkingDirectory }
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    foreach ($k in $EnvVars.Keys) { $psi.EnvironmentVariables[$k] = $EnvVars[$k] }
    return [System.Diagnostics.Process]::Start($psi)
}

# File-redirected peer for programs that do NOT wait on Enter (no stdin pipe).
function Start-LfFilePeer {
    param([string]$FileName, [string]$Arguments = '', [string]$WorkingDirectory = '', [string]$LogName = 'peer')
    Initialize-LfTempDirs
    $out = Join-Path $LfLogDir ($LogName + '.out')
    $err = Join-Path $LfLogDir ($LogName + '.err')
    $splat = @{ FilePath = $FileName; PassThru = $true; WindowStyle = 'Hidden'; RedirectStandardOutput = $out; RedirectStandardError = $err }
    if ($Arguments) { $splat['ArgumentList'] = $Arguments }
    if ($WorkingDirectory) { $splat['WorkingDirectory'] = $WorkingDirectory }
    return Start-Process @splat
}

function Stop-LfPeer {
    param($Process, [switch]$Graceful)
    if ($null -eq $Process) { return }
    try {
        if (-not $Process.HasExited) {
            if ($Graceful) { try { $Process.StandardInput.WriteLine(''); $Process.WaitForExit(3000) | Out-Null } catch {} }
            if (-not $Process.HasExited) { $Process.Kill() }
        }
    } catch {}
}

function Stop-LfDemoProcesses {
    foreach ($n in @('cross_service', 'cross_node', 'cross_call', 'CrossService', 'CrossNode', 'CrossCall')) {
        Get-Process -Name $n -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    }
}