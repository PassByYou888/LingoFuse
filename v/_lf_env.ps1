# =============================================================================
# _lf_env.ps1 -- shared helpers for check_env.ps1 / build.ps1 / clean.ps1 /
#                test.ps1 of the V LingoFuse binding.
#
# Dot-source this file; do not run it directly.
#
# Paths are resolved relative to this script's directory (the `v/` folder) or
# dynamically at runtime; no absolute path to the toolchain is required.
# ALL build outputs and logs go to <temp>\lf\v (per project policy).
# =============================================================================
# Native compilers write diagnostics to stderr; with the default 'Stop' those
# become terminating errors under Windows PowerShell 5.1. Callers check
# $LASTEXITCODE explicitly, so keep native output non-terminating.
$ErrorActionPreference = 'Continue'

$script:LfRoot     = $PSScriptRoot                    # ...\lingofuse\v
$script:LfTempRoot = if ($env:LF_TEMP_ROOT) { $env:LF_TEMP_ROOT } else { Join-Path ([System.IO.Path]::GetTempPath()) 'lf\v' }
$script:LfBuildDir = Join-Path $LfTempRoot 'build'
$script:LfTmpDir   = Join-Path $LfTempRoot 'tmp'
$script:LfLogDir   = Join-Path $LfTempRoot 'logs'
$script:LfDllName  = 'LingoFuse64.dll'
$script:LfAuxDlls  = @('z_ipc_64.dll', 'mimalloc64.dll', 'mimalloc-redirect.dll')

function Write-LfHeader { param([string]$Text) Write-Host ''; Write-Host ('=' * 72) -ForegroundColor DarkCyan; Write-Host "  $Text" -ForegroundColor Cyan; Write-Host ('=' * 72) -ForegroundColor DarkCyan }
function Write-LfOk   { param([string]$T) Write-Host "[ OK ] $T" -ForegroundColor Green }
function Write-LfFail { param([string]$T) Write-Host "[FAIL] $T" -ForegroundColor Red }
function Write-LfInfo { param([string]$T) Write-Host "[INFO] $T" -ForegroundColor Gray }
function Write-LfWarn { param([string]$T) Write-Host "[WARN] $T" -ForegroundColor Yellow }

function Initialize-LfTempDirs {
    foreach ($d in @($LfTempRoot, $LfBuildDir, $LfTmpDir, $LfLogDir)) {
        if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    }
}

function Resolve-LfV {
    param([string]$VPath)
    $cands = @()
    if ($VPath) { $cands += $VPath; $cands += (Join-Path $VPath 'v.exe') }
    if ($env:LF_V) { $cands += $env:LF_V; $cands += (Join-Path $env:LF_V 'v.exe') }
    $cmd = Get-Command v.exe -ErrorAction SilentlyContinue
    if ($cmd) { $cands += $cmd.Source }
    foreach ($c in $cands) {
        if ($c -and (Test-Path -LiteralPath $c -PathType Leaf)) { return (Resolve-Path -LiteralPath $c).Path }
    }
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

# Build one V target. The V compiler is invoked from the binding root so that
# v.mod and the `lingofuse/` module folder resolve without any path flags.
function Build-LfVTarget {
    param([string]$VExe, [string]$Source, [string]$OutExe, [switch]$Release)
    Initialize-LfTempDirs
    $oldTmp = $env:TMP; $oldTemp = $env:TEMP
    $env:TMP = $LfTmpDir; $env:TEMP = $LfTmpDir
    Push-Location $LfRoot
    try {
        $vargs = @('-cc', 'msvc', '-o', $OutExe)
        if ($Release) { $vargs += '-prod' }
        $vargs += $Source
        $log = Join-Path $LfLogDir ((Split-Path -Leaf $OutExe) + '.build.log')
        $output = & $VExe @vargs 2>&1
        $code = $LASTEXITCODE
        if ($output) { $output | Set-Content -LiteralPath $log -Encoding UTF8 }
        return $code
    } finally {
        $env:TMP = $oldTmp; $env:TEMP = $oldTemp
        Pop-Location
    }
}

# Starts an interactive peer binary (C++ / Pascal / Python cross demos wait for
# Enter on stdin) with stdin kept open so it stays alive until we send a line.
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

# Starts a peer whose stdout/stderr go to log files under <temp>\lf\v\logs.
# Use this for chatty peers (e.g. the V node prints per call, which can fill
# an unread pipe and block the process). No stdin redirection is performed.
function Start-LfFilePeer {
    param([string]$FileName, [string]$Arguments = '', [string]$WorkingDirectory = '', [string]$LogName = 'peer')
    Initialize-LfTempDirs
    $out = Join-Path $LfLogDir ($LogName + '.out')
    $err = Join-Path $LfLogDir ($LogName + '.err')
    $splat = @{ FilePath = $FileName; WorkingDirectory = $WorkingDirectory; PassThru = $true; WindowStyle = 'Hidden'; RedirectStandardOutput = $out; RedirectStandardError = $err }
    if ($Arguments) { $splat['ArgumentList'] = $Arguments }
    if (-not $WorkingDirectory) { $splat.Remove('WorkingDirectory') }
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