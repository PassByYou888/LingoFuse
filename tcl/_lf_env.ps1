# =============================================================================
# _lf_env.ps1 -- shared helpers for the Tcl LingoFuse binding scripts.
# Outputs/logs: D:\Temp\lf\tcl
# =============================================================================
$ErrorActionPreference = 'Continue'
$script:LfRoot     = $PSScriptRoot
$script:LfTempRoot = 'D:\Temp\lf\tcl'
$script:LfBuildDir = Join-Path $LfTempRoot 'build'
$script:LfTmpDir   = Join-Path $LfTempRoot 'tmp'
$script:LfLogDir   = Join-Path $LfTempRoot 'logs'
$script:LfOutDll   = 'lf_bridge_tcl.dll'

function Write-LfHeader { param([string]$Text) Write-Host ''; Write-Host ('=' * 72) -ForegroundColor DarkCyan; Write-Host "  $Text" -ForegroundColor Cyan; Write-Host ('=' * 72) -ForegroundColor DarkCyan }
function Write-LfOk   { param([string]$T) Write-Host "[ OK ] $T" -ForegroundColor Green }
function Write-LfFail { param([string]$T) Write-Host "[FAIL] $T" -ForegroundColor Red }
function Write-LfInfo { param([string]$T) Write-Host "[INFO] $T" -ForegroundColor Gray }

function Initialize-LfTempDirs {
    foreach ($d in @($LfTempRoot, $LfBuildDir, $LfTmpDir, $LfLogDir)) {
        if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    }
}
function Resolve-LfTclsh {
    param([string]$TclPath)
    $cands = @()
    if ($TclPath) { $cands += $TclPath; $cands += (Join-Path $TclPath 'tclsh91.exe'); $cands += (Join-Path $TclPath 'bin\tclsh91.exe') }
    if ($env:LF_TCLSH) { $cands += $env:LF_TCLSH }
    $cands += 'D:\Temp\lf\toolchains\tcl\src\tcl9.1.0\win\Release_AMD64_VC1944\tclsh91.exe'
    $cands += 'D:\Temp\lf\toolchains\tcl\bin\tclsh91.exe'
    foreach ($c in $cands) { if ($c -and (Test-Path -LiteralPath $c -PathType Leaf)) { return (Resolve-Path -LiteralPath $c).Path } }
    return $null
}
function Resolve-LfVcVars {
    $cands = @('C:\Program Files\Microsoft Visual Studio\2022\Community\VC\Auxiliary\Build\vcvars64.bat',
               'C:\Program Files\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat',
               'C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat')
    foreach ($c in $cands) { if (Test-Path -LiteralPath $c -PathType Leaf) { return $c } }
    return $null
}
function Resolve-LfTclSrc {
    $cands = @('D:\Temp\lf\toolchains\tcl\src\tcl9.1.0', 'D:\Temp\lf\toolchains\tcl\src\tcl9.1.0\tcl9.1.0')
    if ($env:LF_TCLSRC) { $cands = @($env:LF_TCLSRC) + $cands }
    foreach ($c in $cands) { if (Test-Path -LiteralPath (Join-Path $c 'generic\tcl.h') -PathType Leaf) { return (Resolve-Path -LiteralPath $c).Path } }
    return $null
}
function Resolve-LfTclLib {
    param([string]$TclSrc, [string]$TclExe)
    $dirs = @()
    if ($TclExe) { $dirs += (Split-Path -Parent $TclExe) }
    if ($TclSrc) { $dirs += (Join-Path $TclSrc 'win\Release_AMD64_VC1944'); $dirs += (Join-Path $TclSrc 'win\Release') }
    foreach ($d in $dirs) { if ($d -and (Test-Path -LiteralPath (Join-Path $d 'tclstub.lib') -PathType Leaf)) { return (Resolve-Path -LiteralPath $d).Path } }
    return $null
}
function Resolve-LfRuntimeDir {
    param([string]$BinaryDir)
    $cands = @()
    if ($BinaryDir) { $cands += $BinaryDir }
    if ($env:LF_RUNTIME) { $cands += $env:LF_RUNTIME }
    $cands += (Join-Path (Split-Path -Parent $LfRoot) 'Binary')
    $cands += 'x:\lingofuse\Binary'
    foreach ($c in $cands) { if ($c -and (Test-Path -LiteralPath (Join-Path $c 'LingoFuse64.dll') -PathType Leaf)) { return (Resolve-Path -LiteralPath $c).Path } }
    return $null
}