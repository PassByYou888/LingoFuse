# =============================================================================
# build.ps1 -- builds the D LingoFuse binding unit test into D:\Temp\lf\d\build.
# =============================================================================
param([switch]$Release, [string]$DmdPath, [string]$GccPath, [string]$RuntimeDir)
. (Join-Path $PSScriptRoot '_lf_env.ps1')
Write-LfHeader 'LingoFuse D binding -- build'
Initialize-LfTempDirs
$dmd = Resolve-LfDmd $DmdPath
$gcc = if ($GccPath) { $GccPath } else { Resolve-LfGcc }
$rt = Resolve-LfRuntimeDir $RuntimeDir
if (-not $dmd) { Write-LfFail 'dmd.exe not found'; exit 1 }
if (-not $gcc) { Write-LfFail 'gcc.exe (MinGW-w64) not found'; exit 1 }
if (-not $rt) { Write-LfFail 'LingoFuse64.dll runtime directory not found'; exit 1 }
Write-LfInfo "dmd    : $dmd"
Write-LfInfo "runtime: $rt"

if ((Build-LfBridgeDll $gcc) -ne 0) { Write-LfFail 'lf_bridge.dll build failed (see logs\lf_bridge.build.log)'; exit 1 }
Copy-LfRuntime $rt

$outExe = Join-Path $LfBuildDir 'test_unit.exe'
$log = Join-Path $LfLogDir 'dmd.build.log'
$dmdArgs = @('-m64', "-of=$outExe")
if ($Release) { $dmdArgs += @('-O', '-release') }
$dmdArgs += @((Join-Path $LfRoot 'lingofuse\lingofuse.d'), (Join-Path $LfRoot 'tests\test_unit.d'), (Join-Path $LfBuildDir 'lf_bridge.lib'))
$env:PATH = (Split-Path $dmd) + ';' + $env:PATH
Push-Location $LfTmpDir
try { $output = & $dmd @dmdArgs 2>&1; $code = $LASTEXITCODE } finally { Pop-Location }
if ($output) { $output | Set-Content -LiteralPath $log -Encoding UTF8 }
if ($code -ne 0) { Write-LfFail "dmd build failed ($code)"; $output | Select-Object -First 20 | ForEach-Object { Write-Host $_ }; exit 1 }
Write-LfOk "built: $outExe"
exit 0