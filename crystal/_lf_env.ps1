# _lf_env.ps1 -- shared helpers for the Crystal LingoFuse binding scripts.
$ErrorActionPreference = 'Continue'
$script:LfRoot = $PSScriptRoot
$script:LfTempRoot = 'D:\Temp\lf\crystal'
$script:LfBuildDir = Join-Path $LfTempRoot 'build'
$script:LfTmpDir = Join-Path $LfTempRoot 'tmp'
$script:LfLogDir = Join-Path $LfTempRoot 'logs'
function Write-LfHeader { param([string]$T) Write-Host ''; Write-Host ('=' * 72) -ForegroundColor DarkCyan; Write-Host "  $T" -ForegroundColor Cyan; Write-Host ('=' * 72) -ForegroundColor DarkCyan }
function Write-LfOk { param([string]$T) Write-Host "[ OK ] $T" -ForegroundColor Green }
function Write-LfFail { param([string]$T) Write-Host "[FAIL] $T" -ForegroundColor Red }
function Write-LfInfo { param([string]$T) Write-Host "[INFO] $T" -ForegroundColor Gray }
function Initialize-LfTempDirs { foreach ($d in @($LfTempRoot,$LfBuildDir,$LfTmpDir,$LfLogDir)) { if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null } } }
function Resolve-LfCrystal { $c=@($env:LF_CRYSTAL,'D:\Temp\lf\toolchains\crystal\crystal.exe'); foreach($x in $c){ if($x -and (Test-Path -LiteralPath $x)){ return (Resolve-Path -LiteralPath $x).Path } }; return $null }
function Resolve-LfGcc { $c=@('C:\mingw64\bin\gcc.exe','C:\msys64\mingw64\bin\gcc.exe'); foreach($x in $c){ if(Test-Path -LiteralPath $x){ return $x } }; return $null }
function Resolve-LfVcVars { $c=@('C:\Program Files\Microsoft Visual Studio\2022\Community\VC\Auxiliary\Build\vcvars64.bat','C:\Program Files\Microsoft Visual Studio\2022\BuildTools\VC\Auxiliary\Build\vcvars64.bat'); foreach($x in $c){ if(Test-Path -LiteralPath $x){ return $x } }; return $null }
function Resolve-LfRuntimeDir { param([string]$D) $c=@($D,$env:LF_RUNTIME,(Join-Path (Split-Path -Parent $LfRoot) 'Binary'),'x:\lingofuse\Binary'); foreach($x in $c){ if($x -and (Test-Path -LiteralPath (Join-Path $x 'LingoFuse64.dll'))){ return (Resolve-Path -LiteralPath $x).Path } }; return $null }
function Build-LfBridge { param([string]$Gcc) Initialize-LfTempDirs; $out=Join-Path $LfBuildDir 'lf_bridge.dll'; $lib=Join-Path $LfBuildDir 'lf_bridge.lib'; $o = & $Gcc -shared -O2 -o $out (Join-Path $LfRoot 'lingofuse\lf_bridge.c') '-Wl,--export-all-symbols' "-Wl,--out-implib,$lib" 2>&1; $o | Set-Content -LiteralPath (Join-Path $LfLogDir 'lf_bridge.build.log') -Encoding UTF8; return $LASTEXITCODE }