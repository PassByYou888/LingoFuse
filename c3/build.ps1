# build.ps1 -- builds lf_bridge.dll/.lib (MinGW) and compiles tests\test_unit.c3 with c3c.
param([string]$C3cPath, [string]$GccPath, [string]$RuntimeDir)
. (Join-Path $PSScriptRoot '_lf_env.ps1')
Write-LfHeader 'LingoFuse C3 binding -- build'
$c3c = Resolve-LfC3c; if ($C3cPath) { $c3c = $C3cPath }
$gcc = if ($GccPath) { $GccPath } else { Resolve-LfGcc }
$rt = Resolve-LfRuntimeDir $RuntimeDir
if (-not $c3c) { Write-LfFail 'c3c.exe not found'; exit 1 }
if (-not $gcc) { Write-LfFail 'gcc.exe (MinGW-w64) not found'; exit 1 }
if (-not $rt) { Write-LfFail 'LingoFuse64.dll runtime directory not found'; exit 1 }
if ((Build-LfBridge $gcc) -ne 0) { Write-LfFail 'lf_bridge build failed'; exit 1 }
Initialize-LfTempDirs
$out = Join-Path $LfBuildDir 'test_unit'
$log = Join-Path $LfLogDir 'build.log'
Push-Location $LfBuildDir
$o = & $c3c compile (Join-Path $LfRoot 'lingofuse\lingofuse.c3') (Join-Path $LfRoot 'tests\test_unit.c3') '-L' $LfBuildDir '-l' 'lf_bridge' '-o' 'test_unit' 2>&1
$code = $LASTEXITCODE
Pop-Location
$o | Set-Content -LiteralPath $log -Encoding UTF8
if ($code -ne 0 -or -not (Test-Path -LiteralPath "$out.exe")) { $o | Select-Object -Last 8 | ForEach-Object { Write-Host $_ }; Write-LfFail 'c3c build failed (logs\build.log)'; exit 1 }
Write-LfOk "built $out.exe"
exit 0