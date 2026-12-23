# =============================================================================
# _lf_env.ps1 -- shared helpers for the Odin LingoFuse binding scripts.
# Dot-source only. All build output lives under <temp>\lf\odin.
# =============================================================================
$ErrorActionPreference = 'Continue'

$script:LfRoot     = $PSScriptRoot                    # ...\lingofuse\odin
$script:LfTempRoot = if ($env:LF_TEMP_ROOT) { $env:LF_TEMP_ROOT } else { Join-Path ([System.IO.Path]::GetTempPath()) 'lf\odin' }
$script:LfBuildDir = Join-Path $LfTempRoot 'build'
$script:LfTmpDir   = Join-Path $LfTempRoot 'tmp'
$script:LfLogDir   = Join-Path $LfTempRoot 'logs'
$script:LfBrDir    = Join-Path $LfTempRoot 'bridge'
$script:LfDllName  = 'LingoFuse64.dll'
$script:LfAuxDlls  = @('z_ipc_64.dll', 'mimalloc64.dll', 'mimalloc-redirect.dll')

function Write-LfHeader { param([string]$Text) Write-Host ''; Write-Host ('=' * 72) -ForegroundColor DarkCyan; Write-Host "  $Text" -ForegroundColor Cyan; Write-Host ('=' * 72) -ForegroundColor DarkCyan }
function Write-LfOk   { param([string]$T) Write-Host "[ OK ] $T" -ForegroundColor Green }
function Write-LfFail { param([string]$T) Write-Host "[FAIL] $T" -ForegroundColor Red }
function Write-LfInfo { param([string]$T) Write-Host "[INFO] $T" -ForegroundColor Gray }
function Write-LfWarn { param([string]$T) Write-Host "[WARN] $T" -ForegroundColor Yellow }

function Initialize-LfTempDirs {
    foreach ($d in @($LfTempRoot, $LfBuildDir, $LfTmpDir, $LfLogDir, $LfBrDir, (Join-Path $LfBrDir 'obj'))) {
        if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    }
}

function Resolve-LfOdin {
    param([string]$OdinPath)
    $cands = @()
    if ($OdinPath) { $cands += $OdinPath; $cands += (Join-Path $OdinPath 'odin.exe') }
    if ($env:LF_ODIN) { $cands += $env:LF_ODIN; $cands += (Join-Path $env:LF_ODIN 'odin.exe') }
    $cmd = Get-Command odin.exe -ErrorAction SilentlyContinue
    if ($cmd) { $cands += $cmd.Source }
    foreach ($c in $cands) {
        if ($c -and (Test-Path -LiteralPath $c -PathType Leaf)) { return (Resolve-Path -LiteralPath $c).Path }
    }
    return $null
}

function Resolve-LfTool([string]$Name) {
    $cmd = Get-Command $Name -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    $llvm = Join-Path $env:ProgramFiles 'LLVM\bin'
    $p = Join-Path $llvm ($Name + '.exe')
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

# Compile lingofuse\lf_bridge.c into an MSVC-ABI static library so Odin's
# foreign import "lf_bridge.lib" can link against it.
function Build-LfOdinBridge {
    Initialize-LfTempDirs
    $clang = Resolve-LfTool 'clang.exe'
    $ar = Resolve-LfTool 'llvm-lib.exe'
    if (-not $clang -or -not $ar) { Write-LfFail 'clang.exe / llvm-lib.exe not found (install LLVM or add it to PATH)'; return 1 }
    $pkg = Join-Path $LfRoot 'lingofuse'
    $obj = Join-Path $LfBrDir 'obj\lf_bridge.obj'
    $lib = Join-Path $LfBrDir 'lf_bridge.lib'
    $oldTmp = $env:TMP; $oldTemp = $env:TEMP
    $env:TMP = $LfTmpDir; $env:TEMP = $LfTmpDir
    try {
        $o1 = & $clang --target=x86_64-pc-windows-msvc -c -O2 -I $pkg -o $obj (Join-Path $pkg 'lf_bridge.c') 2>&1
        if ($LASTEXITCODE -ne 0) { Write-LfFail 'clang failed to compile lf_bridge.c'; if ($o1) { $o1 | Select-Object -First 20 | ForEach-Object { Write-LfInfo $_ } }; return 1 }
        $o2 = & $ar /nologo "/out:$lib" $obj 2>&1
        if ($LASTEXITCODE -ne 0) { Write-LfFail 'llvm-lib failed'; if ($o2) { $o2 | Select-Object -First 20 | ForEach-Object { Write-LfInfo $_ } }; return 1 }
    } finally {
        $env:TMP = $oldTmp; $env:TEMP = $oldTemp
    }
    return 0
}

# Build one Odin source file (single-file package mode) into the temp build dir.
# The repo is never written to: -out and TMP both point under <temp>\lf\odin.
function Build-LfOdinTarget {
    param([string]$OdinExe, [string]$Source, [string]$OutExe)
    Initialize-LfTempDirs
    $oldTmp = $env:TMP; $oldTemp = $env:TEMP
    $env:TMP = $LfTmpDir; $env:TEMP = $LfTmpDir
    $log = Join-Path $LfLogDir ((Split-Path -Leaf $OutExe) + '.build.log')
    Push-Location $LfRoot
    try {
        $out = & $OdinExe build $Source -file "-out:$OutExe" "-extra-linker-flags:/LIBPATH:$LfBrDir" 2>&1
        $code = $LASTEXITCODE
        if ($out) { $out | Set-Content -LiteralPath $log -Encoding UTF8 }
        return $code
    } finally {
        $env:TMP = $oldTmp; $env:TEMP = $oldTemp
        Pop-Location
    }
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