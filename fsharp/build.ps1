# =============================================================================
# build.ps1 -- builds the F# LingoFuse binding test targets into
#              D:\Temp\lf\fsharp\build.
# Usage: powershell -ExecutionPolicy Bypass -File build.ps1 [-Release]
# =============================================================================
param([switch]$Release, [string]$DotnetPath, [string]$GccPath, [string]$RuntimeDir)
. (Join-Path $PSScriptRoot '_lf_env.ps1')
Write-LfHeader 'LingoFuse F# binding -- build'
Initialize-LfTempDirs

$dotnet = Resolve-LfDotnet $DotnetPath
$gcc = Resolve-LfGcc
if ($GccPath) { $gcc = $GccPath }
$rt = Resolve-LfRuntimeDir $RuntimeDir
if (-not $dotnet) { Write-LfFail 'dotnet.exe not found'; exit 1 }
if (-not $gcc) { Write-LfFail 'gcc.exe (MinGW-w64) not found; needed to compile lf_bridge.dll'; exit 1 }
if (-not $rt) { Write-LfFail 'LingoFuse64.dll runtime directory not found'; exit 1 }
Write-LfInfo "dotnet : $dotnet"
Write-LfInfo "gcc    : $gcc"
Write-LfInfo "runtime: $rt"

Write-LfInfo 'Compiling lf_bridge.dll ...'
if ((Build-LfBridgeDll $gcc) -ne 0) { Write-LfFail 'lf_bridge.dll build failed (see logs\lf_bridge.build.log)'; exit 1 }
Write-LfOk 'lf_bridge.dll built'
Copy-LfRuntime $rt

$proj = Join-Path $LfRoot 'tests\TestUnit.fsproj'
$log = Join-Path $LfLogDir 'dotnet.build.log'
$cfg = if ($Release) { 'Release' } else { 'Debug' }
$output = & $dotnet build $proj -c $cfg -o $LfBuildDir --nologo -v minimal 2>&1
$code = $LASTEXITCODE
if ($output) { $output | Set-Content -LiteralPath $log -Encoding UTF8 }
if ($code -ne 0) { Write-LfFail "dotnet build failed ($code)"; $output | Select-Object -Last 15 | ForEach-Object { Write-Host $_ }; exit 1 }
# Re-copy the bridge DLL because dotnet build may clean the output folder.
if ((Build-LfBridgeDll $gcc) -ne 0) { Write-LfFail 'lf_bridge.dll rebuild failed'; exit 1 }
Copy-LfRuntime $rt
Write-LfOk "built: $(Join-Path $LfBuildDir 'test_unit.exe')"
exit 0