# build.ps1 -- builds lf_bridge.dll/.lib (MinGW) and compiles tests\test_unit.cr (Crystal + MSVC linker).
param([string]$CrystalPath, [string]$GccPath, [string]$RuntimeDir)
. (Join-Path $PSScriptRoot '_lf_env.ps1')
Write-LfHeader 'LingoFuse Crystal binding -- build'
$cr = Resolve-LfCrystal; if ($CrystalPath) { $cr = $CrystalPath }
$gcc = if ($GccPath) { $GccPath } else { Resolve-LfGcc }
$vc = Resolve-LfVcVars
$rt = Resolve-LfRuntimeDir $RuntimeDir
if (-not $cr) { Write-LfFail 'crystal.exe not found'; exit 1 }
if (-not $gcc) { Write-LfFail 'gcc.exe (MinGW-w64) not found'; exit 1 }
if (-not $vc) { Write-LfFail 'vcvars64.bat not found'; exit 1 }
if (-not $rt) { Write-LfFail 'LingoFuse64.dll runtime directory not found'; exit 1 }
if ((Build-LfBridge $gcc) -ne 0) { Write-LfFail 'lf_bridge build failed'; exit 1 }
$crDir = Split-Path -Parent $cr
$env:CRYSTAL_LIBRARY_PATH = "$LfBuildDir;$crDir\lib"
$cmd = "call `"$vc`" >nul && cd /d `"$LfBuildDir`" && `"$cr`" build `"$LfRoot\tests\test_unit.cr`" -o test_unit.exe 2>&1"
$o = cmd /c $cmd 2>&1; $code = $LASTEXITCODE
$o | Set-Content -LiteralPath (Join-Path $LfLogDir 'build.log') -Encoding UTF8
if ($code -ne 0) { $o | Select-Object -Last 8 | ForEach-Object { Write-Host $_ }; Write-LfFail 'crystal build failed (logs\build.log)'; exit 1 }
Copy-Item -LiteralPath (Join-Path $crDir '*.dll') -Destination $LfBuildDir -Force -ErrorAction SilentlyContinue
Write-LfOk "built $(Join-Path $LfBuildDir 'test_unit.exe')"
exit 0