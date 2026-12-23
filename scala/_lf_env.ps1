# =============================================================================
# _lf_env.ps1 -- shared helpers for the Scala LingoFuse binding scripts.
# Outputs/logs: D:\Temp\lf\scala
# =============================================================================
$ErrorActionPreference = 'Continue'
$script:LfRoot     = $PSScriptRoot
$script:LfTempRoot = 'D:\Temp\lf\scala'
$script:LfBuildDir = Join-Path $LfTempRoot 'build'
$script:LfTmpDir   = Join-Path $LfTempRoot 'tmp'
$script:LfLogDir   = Join-Path $LfTempRoot 'logs'
$script:LfDllName  = 'LingoFuse64.dll'
$script:LfAuxDlls  = @('z_ipc_64.dll', 'mimalloc64.dll', 'mimalloc-redirect.dll')
$script:LfScalaHome = 'D:\Temp\lf\toolchains\scala\scala3-3.10.1-x86_64-pc-win32'
$script:LfJnaJar = 'T:\LingoFuse_Windows_Packages_2026-12-23\31_Scala\jna-5.17.0.jar'

function Write-LfHeader { param([string]$Text) Write-Host ''; Write-Host ('=' * 72) -ForegroundColor DarkCyan; Write-Host "  $Text" -ForegroundColor Cyan; Write-Host ('=' * 72) -ForegroundColor DarkCyan }
function Write-LfOk   { param([string]$T) Write-Host "[ OK ] $T" -ForegroundColor Green }
function Write-LfFail { param([string]$T) Write-Host "[FAIL] $T" -ForegroundColor Red }
function Write-LfInfo { param([string]$T) Write-Host "[INFO] $T" -ForegroundColor Gray }

function Initialize-LfTempDirs {
    foreach ($d in @($LfTempRoot, $LfBuildDir, $LfTmpDir, $LfLogDir, (Join-Path $LfBuildDir 'classes'))) {
        if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
    }
}
function Resolve-LfJava {
    $cands = @()
    if ($env:JAVA_HOME) { $cands += (Join-Path $env:JAVA_HOME 'bin\java.exe') }
    $cmd = Get-Command java.exe -ErrorAction SilentlyContinue
    if ($cmd) { $cands += $cmd.Source }
    $cands += 'C:\Java\jdk-26.0.2\bin\java.exe'
    foreach ($c in $cands) { if ($c -and (Test-Path -LiteralPath $c -PathType Leaf)) { return (Resolve-Path -LiteralPath $c).Path } }
    return $null
}
function Resolve-LfGcc {
    $cands = @('C:\mingw64\bin\gcc.exe', 'C:\msys64\mingw64\bin\gcc.exe')
    $cmd = Get-Command gcc.exe -ErrorAction SilentlyContinue
    if ($cmd) { $cands += $cmd.Source }
    foreach ($c in $cands) { if ($c -and (Test-Path -LiteralPath $c -PathType Leaf)) { return (Resolve-Path -LiteralPath $c).Path } }
    return $null
}
function Resolve-LfRuntimeDir {
    param([string]$BinaryDir)
    $cands = @()
    if ($BinaryDir) { $cands += $BinaryDir }
    if ($env:LF_RUNTIME) { $cands += $env:LF_RUNTIME }
    $cands += (Join-Path (Split-Path -Parent $LfRoot) 'Binary')
    $cands += 'x:\lingofuse\Binary'
    foreach ($c in $cands) { if ($c -and (Test-Path -LiteralPath (Join-Path $c $LfDllName) -PathType Leaf)) { return (Resolve-Path -LiteralPath $c).Path } }
    return $null
}
function Copy-LfRuntime {
    param([string]$RuntimeDir)
    foreach ($n in @($LfDllName) + $LfAuxDlls) {
        $src = Join-Path $RuntimeDir $n
        if (Test-Path -LiteralPath $src) { Copy-Item -LiteralPath $src -Destination $LfBuildDir -Force }
    }
}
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
# Full classpath: the tiny Scala 3 launcher jars reference ../maven2 jars via
# their manifest; building the explicit list avoids relying on manifest expansion.
function Get-LfScalaClasspath {
    param([string]$JnaJar)
    $jars = Get-ChildItem (Join-Path $LfScalaHome 'maven2') -Recurse -Filter '*.jar' | ForEach-Object { $_.FullName }
    return (@((Join-Path $LfScalaHome 'lib\scala.jar'), (Join-Path $LfScalaHome 'lib\with_compiler.jar'), $JnaJar) + $jars) -join ';'
}