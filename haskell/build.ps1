# build.ps1 -- builds lf_bridge.dll/.lib (MinGW) and compiles tests\test_unit.hs with GHC.
param([string]$GhcPath, [string]$GccPath, [string]$RuntimeDir)
. (Join-Path $PSScriptRoot '_lf_env.ps1')
Write-LfHeader 'LingoFuse Haskell binding -- build'
$ghc = if ($GhcPath) { $GhcPath } else { Resolve-LfGhc }
$gcc = if ($GccPath) { $GccPath } else { Resolve-LfGcc }
$rt = Resolve-LfRuntimeDir $RuntimeDir
if (-not $ghc) { Write-LfFail 'ghc.exe not found'; exit 1 }
if (-not $gcc) { Write-LfFail 'gcc.exe (MinGW-w64) not found'; exit 1 }
if (-not $rt) { Write-LfFail 'LingoFuse64.dll runtime directory not found'; exit 1 }
if ((Build-LfBridge $gcc) -ne 0) { Write-LfFail 'lf_bridge build failed'; exit 1 }
Initialize-LfTempDirs
$out = Join-Path $LfBuildDir 'test_unit.exe'
$log = Join-Path $LfLogDir 'build.log'
Push-Location $LfRoot
$o = & $ghc -O1 -ilingofuse '-outputdir' $LfTmpDir (Join-Path $LfRoot 'tests\test_unit.hs') "-L$LfBuildDir" '-l' 'lf_bridge' '-o' $out 2>&1
$code = $LASTEXITCODE
Pop-Location
$o | Set-Content -LiteralPath $log -Encoding UTF8
foreach ($d in @('LingoFuse64.dll','z_ipc_64.dll','mimalloc64.dll','mimalloc-redirect.dll')) { $s = Join-Path $rt $d; if (Test-Path -LiteralPath $s) { Copy-Item -LiteralPath $s -Destination (Join-Path $LfBuildDir $d) -Force } }
if ($code -ne 0 -or -not (Test-Path -LiteralPath $out)) { $o | Select-Object -Last 10 | ForEach-Object { Write-Host $_ }; Write-LfFail 'ghc build failed (logs\build.log)'; exit 1 }
Write-LfOk "built $out"
exit 0