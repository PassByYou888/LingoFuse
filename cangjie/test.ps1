# test.ps1 -- runs the Cangjie unit tests against the built exe.
param([string]$RuntimeDir, [string]$CangjieHome)
. (Join-Path $PSScriptRoot '_lf_env.ps1')
Write-LfHeader 'LingoFuse Cangjie binding -- unit tests'
$home2 = Resolve-LfCangjieHome; if ($CangjieHome) { $home2 = $CangjieHome }
if ($home2) { Set-LfCangjieEnv $home2 }
$exe = Join-Path $LfBuildDir 'test_unit.exe'
if (-not (Test-Path -LiteralPath $exe)) { Write-LfFail "missing $exe (run build.ps1 first)"; exit 1 }
$out = Join-Path $LfLogDir 'test_unit.out.txt'
$err = Join-Path $LfLogDir 'test_unit.err.txt'
$p = Start-Process -FilePath $exe -WorkingDirectory $LfRoot -NoNewWindow -PassThru -Wait -RedirectStandardOutput $out -RedirectStandardError $err
if (Test-Path -LiteralPath $out) { Get-Content -LiteralPath $out -Encoding UTF8 | Where-Object { $_ -match '^\[(PASS|FAIL|RESULT)\]' } | ForEach-Object { if ($_ -match '^\[PASS\]') { Write-Host $_ -ForegroundColor Green } elseif ($_ -match '^\[FAIL\]') { Write-Host $_ -ForegroundColor Red } else { Write-Host $_ -ForegroundColor Cyan } } }
if ($p.ExitCode -eq 0) { Write-LfOk 'test_unit passed (exit 0)' } else { Write-LfFail "test_unit failed (exit $($p.ExitCode))"; if (Test-Path -LiteralPath $err) { Get-Content -LiteralPath $err | Select-Object -First 5 | ForEach-Object { Write-Host $_ -ForegroundColor Yellow } } }
exit $p.ExitCode