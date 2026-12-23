# =============================================================================
# _lf_env.ps1 -- shared helpers for check_env.ps1 / build.ps1 / clean.ps1 /
#                test.ps1 of the Gleam LingoFuse binding.
#
# Dot-source this file; do not run it directly.
#
# Paths are resolved relative to this script's directory (the `gleam/` folder)
# or dynamically at runtime; no absolute path to the toolchain is required.
# ALL build outputs and logs go to <temp>\lf\gleam (per project policy); the
# repository is never written to by the scripts.
# =============================================================================
# Native compilers write diagnostics to stderr; with the default 'Stop' those
# become terminating errors under Windows PowerShell 5.1. Callers check
# $LASTEXITCODE explicitly, so keep native output non-terminating.
$ErrorActionPreference = 'Continue'

$script:LfRoot     = $PSScriptRoot                    # ...\lingofuse\gleam
$script:LfTempRoot = if ($env:LF_TEMP_ROOT) { $env:LF_TEMP_ROOT } else { Join-Path ([System.IO.Path]::GetTempPath()) 'lf\gleam' }
$script:LfBuildDir = Join-Path $LfTempRoot 'build'
$script:LfTmpDir   = Join-Path $LfTempRoot 'tmp'
$script:LfLogDir   = Join-Path $LfTempRoot 'logs'
$script:LfProjDir  = Join-Path $LfTmpDir 'proj'
$script:LfEbinDir  = Join-Path $LfProjDir 'build\dev\erlang\lingofuse\ebin'
# The NIF is kept outside the staged Gleam package directory because
# `gleam build` replaces the package's own output directory on every build.
$script:LfNifDir   = $LfBuildDir
$script:LfNifDll   = Join-Path $LfBuildDir 'lf_nif.dll'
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

# --- toolchain resolution ----------------------------------------------------

function Resolve-LfGleam {
    param([string]$GleamPath)
    $cands = @()
    if ($GleamPath) { $cands += $GleamPath; $cands += (Join-Path $GleamPath 'gleam.exe') }
    if ($env:LF_GLEAM) { $cands += $env:LF_GLEAM; $cands += (Join-Path $env:LF_GLEAM 'gleam.exe') }
    $cmd = Get-Command gleam.exe -ErrorAction SilentlyContinue
    if ($cmd) { $cands += $cmd.Source }
    foreach ($c in $cands) {
        if ($c -and (Test-Path -LiteralPath $c -PathType Leaf)) { return (Resolve-Path -LiteralPath $c).Path }
    }
    return $null
}

function Resolve-LfErl {
    param([string]$ErlPath)
    $cands = @()
    if ($ErlPath) {
        $cands += $ErlPath
        $cands += (Join-Path $ErlPath 'erl.exe')
        $cands += (Join-Path $ErlPath 'bin\erl.exe')
    }
    if ($env:LF_ERL) {
        $cands += $env:LF_ERL
        $cands += (Join-Path $env:LF_ERL 'erl.exe')
        $cands += (Join-Path $env:LF_ERL 'bin\erl.exe')
    }
    $cmd = Get-Command erl.exe -ErrorAction SilentlyContinue
    if ($cmd) { $cands += $cmd.Source }
    foreach ($root in @((Join-Path $env:ProgramFiles 'Erlang*'))) {
        foreach ($d in @(Get-ChildItem -Path $root -Directory -ErrorAction SilentlyContinue)) {
            $cands += (Join-Path $d.FullName 'bin\erl.exe')
        }
    }
    foreach ($c in $cands) {
        if ($c -and (Test-Path -LiteralPath $c -PathType Leaf)) { return (Resolve-Path -LiteralPath $c).Path }
    }
    return $null
}

# Returns the erts include directory that holds erl_nif.h for the given erl.exe.
function Resolve-LfErtsInclude {
    param([string]$ErlExe)
    if (-not $ErlExe) { return $null }
    $binDir = Split-Path -Parent $ErlExe
    $erlRoot = Split-Path -Parent $binDir
    $ertsDirs = @(Get-ChildItem -Path $erlRoot -Directory -Filter 'erts-*' -ErrorAction SilentlyContinue | Sort-Object Name -Descending)
    foreach ($d in $ertsDirs) {
        $inc = Join-Path $d.FullName 'include'
        if (Test-Path -LiteralPath (Join-Path $inc 'erl_nif.h') -PathType Leaf) { return $inc }
    }
    return $null
}

function Resolve-LfClang {
    param([string]$ClangPath)
    $cands = @()
    if ($ClangPath) { $cands += $ClangPath; $cands += (Join-Path $ClangPath 'clang.exe'); $cands += (Join-Path $ClangPath 'bin\clang.exe') }
    if ($env:LF_CLANG) { $cands += $env:LF_CLANG; $cands += (Join-Path $env:LF_CLANG 'clang.exe') }
    $cmd = Get-Command clang.exe -ErrorAction SilentlyContinue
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

# --- project staging and compilation ----------------------------------------

# Copies the Gleam sources into <temp>\lf\gleam\tmp\proj so `gleam build`
# never writes into the repository.  Examples and tests are staged as extra
# modules in src\ (the staging project is disposable).
function Copy-LfGleamProject {
    param([switch]$NoExamples, [switch]$NoTests)
    if (Test-Path -LiteralPath $LfProjDir) {
        Remove-Item -LiteralPath $LfProjDir -Recurse -Force -ErrorAction SilentlyContinue
    }
    $srcDst = Join-Path $LfProjDir 'src'
    New-Item -ItemType Directory -Path $srcDst -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $LfRoot 'gleam.toml') -Destination $LfProjDir -Force
    Copy-Item -Path (Join-Path $LfRoot 'src\*') -Destination $srcDst -Force
    if (-not $NoExamples) {
        $d = Join-Path $LfRoot 'examples'
        if (Test-Path -LiteralPath $d) { Copy-Item -Path (Join-Path $d '*.gleam') -Destination $srcDst -Force }
    }
    if (-not $NoTests) {
        $d = Join-Path $LfRoot 'tests'
        if (Test-Path -LiteralPath $d) { Copy-Item -Path (Join-Path $d '*.gleam') -Destination $srcDst -Force }
    }
}

# Compiles lf_nif.c + lf_bridge.c into the priv directory of the staged project.
function Build-LfGleamNif {
    param([string]$Clang, [string]$ErtsInclude)
    Initialize-LfTempDirs
    $srcDir = Join-Path $LfProjDir 'src'
    $dll = $LfNifDll
    if (Test-Path -LiteralPath $dll) { Remove-Item -LiteralPath $dll -Force -ErrorAction SilentlyContinue }
    $out = & $Clang -shared -O2 -Wno-ignored-attributes -I $ErtsInclude -I $srcDir (Join-Path $srcDir 'lf_nif.c') (Join-Path $srcDir 'lf_bridge.c') -o $dll 2>&1
    $code = $LASTEXITCODE
    $log = Join-Path $LfLogDir 'nif.build.log'
    if ($out) { $out | Set-Content -LiteralPath $log -Encoding UTF8 }
    return $code
}

# Runs `gleam build` inside the staged project and returns the exit code.
function Invoke-LfGleamBuild {
    param([string]$GleamExe)
    $oldTmp = $env:TMP; $oldTemp = $env:TEMP
    $env:TMP = $LfTmpDir; $env:TEMP = $LfTmpDir
    Push-Location $LfProjDir
    try {
        $out = & $GleamExe build 2>&1
        $code = $LASTEXITCODE
        $log = Join-Path $LfLogDir 'gleam.build.log'
        if ($out) { $out | Set-Content -LiteralPath $log -Encoding UTF8 }
        return $code
    } finally {
        $env:TMP = $oldTmp; $env:TEMP = $oldTemp
        Pop-Location
    }
}

# --- running Gleam programs through the Erlang emulator ----------------------

# Runs a compiled Gleam module's main() and captures its output.
# `Arguments` are passed after `-extra` and read by lf_nif:argv/0.
function Invoke-LfGleamProgram {
    param([string]$ErlExe, [string]$Module, [string[]]$Arguments = @())
    $erlArgs = @('-noshell', '-pa', $LfEbinDir, '-s', $Module, 'main', '-s', 'init', 'stop')
    if ($Arguments.Count -gt 0) { $erlArgs += '-extra'; $erlArgs += $Arguments }
    $oldNif = $env:LF_NIF_DIR
    $oldDump = $env:ERL_CRASH_DUMP
    $env:LF_NIF_DIR = $LfNifDir
    $env:ERL_CRASH_DUMP = Join-Path $LfLogDir 'erl_crash.dump'
    Push-Location $LfBuildDir
    try {
        $output = & $ErlExe @erlArgs 2>&1 | Out-String
        $code = $LASTEXITCODE
    } finally {
        Pop-Location
        if ($null -eq $oldNif) { Remove-Item Env:LF_NIF_DIR -ErrorAction SilentlyContinue } else { $env:LF_NIF_DIR = $oldNif }
        if ($null -eq $oldDump) { Remove-Item Env:ERL_CRASH_DUMP -ErrorAction SilentlyContinue } else { $env:ERL_CRASH_DUMP = $oldDump }
    }
    return [pscustomobject]@{ ExitCode = $code; Output = $output }
}

# Starts a Gleam program as a background peer with stdout/stderr redirected to
# files under <temp>\lf\gleam\logs.  Requires $env:LF_NIF_DIR / $env:LF_RUNTIME
# to be set by the caller (children inherit the environment).
function Start-LfErlPeer {
    param([string]$ErlExe, [string]$Module, [string[]]$Arguments = @(), [string]$LogName = 'peer')
    Initialize-LfTempDirs
    $out = Join-Path $LfLogDir ($LogName + '.out')
    $err = Join-Path $LfLogDir ($LogName + '.err')
    $erlArgs = @('-noshell', '-pa', $LfEbinDir, '-s', $Module, 'main', '-s', 'init', 'stop', '-extra') + $Arguments
    $env:LF_NIF_DIR = $LfNifDir
    $env:ERL_CRASH_DUMP = Join-Path $LfLogDir ($LogName + '.crash.dump')
    return Start-Process -FilePath $ErlExe -ArgumentList $erlArgs -WorkingDirectory $LfBuildDir -PassThru -WindowStyle Hidden -RedirectStandardOutput $out -RedirectStandardError $err
}

# --- peer process management (shared with the other bindings) ---------------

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

# Starts a peer whose stdout/stderr go to log files under <temp>\lf\gleam\logs.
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

# Stops a peer including its child processes (erl.exe spawns erlexec.exe).
function Stop-LfPeer {
    param($Process, [switch]$Graceful)
    if ($null -eq $Process) { return }
    try {
        if (-not $Process.HasExited) {
            if ($Graceful) { try { $Process.StandardInput.WriteLine(''); $Process.WaitForExit(3000) | Out-Null } catch {} }
            if (-not $Process.HasExited) {
                & taskkill.exe /PID $Process.Id /T /F 2>$null | Out-Null
                Start-Sleep -Milliseconds 300
                if (-not $Process.HasExited) { $Process.Kill() }
            }
        }
    } catch {}
}

function Stop-LfDemoProcesses {
    foreach ($n in @('cross_service', 'cross_node', 'cross_call', 'CrossService', 'CrossNode', 'CrossCall')) {
        Get-Process -Name $n -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    }
}