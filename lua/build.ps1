# =============================================================================
# build.ps1 -- builds lf_bridge.dll for the LuaJIT LingoFuse binding into
#              D:\Temp\lf\lua\build.
# =============================================================================
param([string]$GccPath, [string]$RuntimeDir)
. (Join-Path $PSScriptRoot '_lf_env.ps1')
Write-LfHeader 'LingoFuse LuaJIT binding -- build'
Initialize-LfTempDirs

$gcc = if ($GccPath) { $GccPath } else { Resolve-LfGcc }
$rt = Resolve-LfRuntimeDir $RuntimeDir
if (-not $gcc) { Write-LfFail 'gcc.exe (MinGW-w64) not found; needed to compile lf_bridge.dll'; exit 1 }
if (-not $rt) { Write-LfFail 'LingoFuse64.dll runtime directory not found'; exit 1 }
Write-LfInfo "gcc    : $gcc"
Write-LfInfo "runtime: $rt"
if ((Build-LfBridgeDll $gcc) -ne 0) { Write-LfFail 'lf_bridge.dll build failed (see logs\lf_bridge.build.log)'; exit 1 }
Write-LfOk "built: $(Join-Path $LfBuildDir 'lf_bridge.dll')"
exit 0