# test.ps1 -- runs the Crystal unit tests against the built exe.
param([string]$RuntimeDir)
. (Join-Path $PSScriptRoot '_lf_env.ps1')
Write-LfHeader 'LingoFuse Crystal binding -- unit tests'
$exe = Join-Path $LfBuildDir 'test_unit.exe'
$rt = Resolve-LfRuntimeDir $RuntimeDir
if (-not (Test-Path -LiteralPath $exe)) { Write-LfFail "missing $exe (run build.ps1 first)"; exit 1 }
$env:LF_RUNTIME = ($rt -replace '\\', '/')
$out = Join-Path $LfLogDir 'test_unit.out.txt'
$p = Start-Process -FilePath $exe -NoNewWindow -PassThru -Wait -RedirectStandardOutput $out
if (Test-Path -LiteralPath $out) { Get-Content -LiteralPath $out -Encoding UTF8 | Where-Object { $_ -match '^\[(PASS|FAIL|RESULT)\]' } | ForEach-Object { if ($_ -match '^\[PASS\]') { Write-Host $_ -ForegroundColor Green } elseif ($_ -match '^\[FAIL\]') { Write-Host $_ -ForegroundColor Red } else { Write-Host $_ -ForegroundColor Cyan } } }
if ($p.ExitCode -eq 0) { Write-LfOk 'test_unit passed (exit 0)' } else { Write-LfFail "test_unit failed (exit $($p.ExitCode))" }
exit $p.ExitCode