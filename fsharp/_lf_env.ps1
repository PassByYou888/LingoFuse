# =============================================================================
# _lf_env.ps1 -- shared helpers for check_env.ps1 / build.ps1 / clean.ps1 /
#                test.ps1 of the F# (.NET) LingoFuse binding.
# Dot-source this file; do not run it directly.
# ALL build outputs and logs go to D:\Temp\lf\fsharp (per project policy).
# =============================================================================
$ErrorActionPreference = 'Continue'

$script:LfRoot     = $PSScriptRoot
$script:LfTempRoot = 'D:\Temp\lf\fsharp'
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

function Resolve-LfDotnet {
    param([string]$DotnetPath)
    $cands = @()
    if ($DotnetPath) { $cands += $DotnetPath }
    if ($env:LF_DOTNET) { $cands += $env:LF_DOTNET }
    $cmd = Get-Command dotnet.exe -ErrorAction SilentlyContinue
    if ($cmd) { $cands += $cmd.Source }
    $cands += 'C:\Program Files\dotnet\dotnet.exe'
    foreach ($c in $cands) {
        if ($c -and (Test-Path -LiteralPath $c -PathType Leaf)) { return (Resolve-Path -LiteralPath $c).Path }
    }
    return $null
}

function Resolve-LfGcc {
    $cands = @()
    $cands += 'C:\mingw64\bin\gcc.exe'
    $cands += 'C:\msys64\mingw64\bin\gcc.exe'
    $cmd = Get-Command gcc.exe -ErrorAction SilentlyContinue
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
    $cands += 'x:\lingofuse\Binary'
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

# Compiles lingofuse\lf_bridge.c into lf_bridge.dll (x64) with the MinGW gcc
# toolchain. The bridge DLL is copied into the build output directory so that
# the .NET P/Invoke declarations ("lf_bridge.dll") resolve from the app folder.
function Build-LfBridgeDll {
    param([string]$GccExe)
    Initialize-LfTempDirs
    $src = Join-Path $LfRoot 'lingofuse\lf_bridge.c'
    $out = Join-Path $LfBuildDir 'lf_bridge.dll'
    $log = Join-Path $LfLogDir 'lf_bridge.build.log'
    $output = & $GccExe -shared -O2 -o $out $src '-Wl,--export-all-symbols' 2>&1
    $code = $LASTEXITCODE
    if ($output) { $output | Set-Content -LiteralPath $log -Encoding UTF8 }
    return $code
}