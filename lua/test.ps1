# =============================================================================
# test.ps1 -- runs the LuaJIT unit tests (tests\test_unit.lua) and prints the
#             captured output. Build first with build.ps1.
# =============================================================================
param([string]$LuaPath, [string]$RuntimeDir)
. (Join-Path $PSScriptRoot '_lf_env.ps1')
Write-LfHeader 'LingoFuse LuaJIT binding -- unit tests'
$luajit = Resolve-LfLuaJit $LuaPath
$rt = Resolve-LfRuntimeDir $RuntimeDir
if (-not $luajit) { Write-LfFail 'luajit.exe not found'; exit 1 }
$bridge = Join-Path $LfBuildDir 'lf_bridge.dll'
if (-not (Test-Path -LiteralPath $bridge)) { Write-LfFail "missing $bridge (run build.ps1 first)"; exit 1 }
$test = Join-Path $LfRoot 'tests\test_unit.lua'
$out = Join-Path $LfLogDir 'test_unit.out.txt'
$err = Join-Path $LfLogDir 'test_unit.err.txt'
$env:LF_BRIDGE = $bridge
$env:LF_RUNTIME = $rt
$p = Start-Process -FilePath $luajit -ArgumentList @("`"$test`"") -NoNewWindow -PassThru -Wait -RedirectStandardOutput $out -RedirectStandardError $err
if (Test-Path -LiteralPath $out) { Get-Content -LiteralPath $out | ForEach-Object { Write-Host $_ } }
if ((Test-Path -LiteralPath $err) -and (Get-Item -LiteralPath $err).Length -gt 0) { Get-Content -LiteralPath $err | ForEach-Object { Write-Host $_ } }
if ($p.ExitCode -eq 0) { Write-LfOk "test_unit passed (exit 0)" } else { Write-LfFail "test_unit failed (exit $($p.ExitCode))" }
exit $p.ExitCode