# =============================================================================
# _lf_env.ps1 -- shared helpers for check_env.ps1 / build.ps1 / clean.ps1 /
#                test.ps1 of the MoonBit LingoFuse binding.
#
# Dot-source this file; do not run it directly.
#
# Paths are resolved relative to this script's directory (the `moonbit/`
# folder) or dynamically at runtime; no absolute path to the toolchain is
# required.  ALL build outputs, the copied project and logs go to
# <temp>\lf\moonbit (per project policy).
# =============================================================================
$ErrorActionPreference = 'Continue'

$script:LfRoot     = $PSScriptRoot                    # ...\lingofuse\moonbit
$script:LfTempRoot = if ($env:LF_TEMP_ROOT) { $env:LF_TEMP_ROOT } else { Join-Path ([System.IO.Path]::GetTempPath()) 'lf\moonbit' }
$script:LfBuildDir = Join-Path $LfTempRoot 'build'
$script:LfProjDir  = Join-Path $LfTempRoot 'proj'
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

# Resolve moon.exe: explicit parameter -> LF_MOON -> PATH -> temp toolchain -> default install.
function Resolve-LfMoon {
    param([string]$MoonPath)
    $cands = @()
    if ($MoonPath) { $cands += $MoonPath; $cands += (Join-Path $MoonPath 'moon.exe'); $cands += (Join-Path $MoonPath 'bin\moon.exe') }
    if ($env:LF_MOON) { $cands += $env:LF_MOON; $cands += (Join-Path $env:LF_MOON 'moon.exe'); $cands += (Join-Path $env:LF_MOON 'bin\moon.exe') }
    $cmd = Get-Command moon.exe -ErrorAction SilentlyContinue
    if ($cmd) { $cands += $cmd.Source }
    if ($env:MOON_HOME) { $cands += (Join-Path $env:MOON_HOME 'bin\moon.exe') }
    if ($env:USERPROFILE) { $cands += (Join-Path $env:USERPROFILE '.moon\bin\moon.exe') }
    foreach ($c in $cands) {
        if ($c -and (Test-Path -LiteralPath $c -PathType Leaf)) { return (Resolve-Path -LiteralPath $c).Path }
    }
    return $null
}

# MoonBit install root (contains bin, lib\core, include).
function Resolve-LfMoonHome {
    param([string]$MoonExe)
    $cands = @()
    if ($env:MOON_HOME) { $cands += $env:MOON_HOME }
    if ($env:MOON_TOOLCHAIN_ROOT) { $cands += $env:MOON_TOOLCHAIN_ROOT }
    if ($MoonExe) { $cands += (Split-Path -Parent (Split-Path -Parent $MoonExe)) }
    foreach ($c in $cands) {
        if ($c -and (Test-Path -LiteralPath (Join-Path $c 'lib\core\moon.mod') -PathType Leaf)) { return $c }
        if ($c -and (Test-Path -LiteralPath (Join-Path $c 'lib\core') -PathType Container)) { return $c }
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

# Copy the repository source into <temp>\lf\moonbit\proj so `moon build`
# never writes _build into the repository itself.
function Copy-LfMoonProject {
    if (Test-Path -LiteralPath $LfProjDir) { Remove-Item -LiteralPath $LfProjDir -Recurse -Force -ErrorAction SilentlyContinue }
    New-Item -ItemType Directory -Path $LfProjDir -Force | Out-Null
    foreach ($n in @('moon.mod', 'src')) {
        $src = Join-Path $LfRoot $n
        if (Test-Path -LiteralPath $src) { Copy-Item -LiteralPath $src -Destination $LfProjDir -Recurse -Force }
    }
}

# Build all packages (library + executable tests/examples) for the native target.
function Build-LfMoonProject {
    param([string]$MoonExe, [string]$MoonHome, [string]$MoonArgs = '')
    Initialize-LfTempDirs
    $oldMoonHome = $env:MOON_HOME
    $oldPath = $env:PATH
    $oldTmp = $env:TMP; $oldTemp = $env:TEMP
    if ($MoonHome) { $env:MOON_HOME = $MoonHome }
    $env:PATH = (Split-Path -Parent $MoonExe) + ';' + $oldPath
    $env:TMP = $LfTmpDir; $env:TEMP = $LfTmpDir
    Push-Location $LfProjDir
    try {
        $moonCmd = @('build', '--target', 'native')
        if ($MoonArgs) { $moonCmd += ($MoonArgs -split ' ') }
        $log = Join-Path $LfLogDir 'moon_build.log'
        $output = & $MoonExe @moonCmd 2>&1
        $code = $LASTEXITCODE
        if ($output) { $output | Set-Content -LiteralPath $log -Encoding UTF8 }
        return $code
    } finally {
        $env:MOON_HOME = $oldMoonHome
        $env:PATH = $oldPath
        $env:TMP = $oldTmp; $env:TEMP = $oldTemp
        Pop-Location
    }
}

function Copy-LfMoonArtifacts {
    $map = @{
        'test_unit'     = 'test_unit\test_unit.exe'
        'cross_service' = 'cross_service\cross_service.exe'
        'cross_node'    = 'cross_node\cross_node.exe'
        'cross_call'    = 'cross_call\cross_call.exe'
    }
    foreach ($k in $map.Keys) {
        $src = Join-Path $LfProjDir ('_build\native\debug\build\' + $map[$k])
        if (Test-Path -LiteralPath $src) {
            Copy-Item -LiteralPath $src -Destination (Join-Path $LfBuildDir ($k + '.exe')) -Force
        }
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

# Starts a peer whose stdout/stderr go to log files under <temp>\lf\moonbit\logs.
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
    foreach ($n in @('cross_service', 'cross_node', 'cross_call', 'test_unit', 'CrossService', 'CrossNode', 'CrossCall')) {
        Get-Process -Name $n -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    }
}