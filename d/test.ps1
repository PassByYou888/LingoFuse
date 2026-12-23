# =============================================================================
# test.ps1 -- runs the D unit tests from D:\Temp\lf\d\build.
# =============================================================================
param([string]$RuntimeDir)
. (Join-Path $PSScriptRoot '_lf_env.ps1')
Write-LfHeader 'LingoFuse D binding -- unit tests'
$exe = Join-Path $LfBuildDir 'test_unit.exe'
$rt = Resolve-LfRuntimeDir $RuntimeDir
if (-not (Test-Path -LiteralPath $exe)) { Write-LfFail "missing $exe (run build.ps1 first)"; exit 1 }
$env:LF_RUNTIME = $rt
$out = Join-Path $LfLogDir 'test_unit.out.txt'
$err = Join-Path $LfLogDir 'test_unit.err.txt'
$p = Start-Process -FilePath $exe -WorkingDirectory $LfBuildDir -NoNewWindow -PassThru -Wait -RedirectStandardOutput $out -RedirectStandardError $err
if (Test-Path -LiteralPath $out) { Get-Content -LiteralPath $out | ForEach-Object { Write-Host $_ } }
if ((Test-Path -LiteralPath $err) -and (Get-Item -LiteralPath $err).Length -gt 0) { Get-Content -LiteralPath $err | ForEach-Object { Write-Host $_ } }
if ($p.ExitCode -eq 0) { Write-LfOk 'test_unit passed (exit 0)' } else { Write-LfFail "test_unit failed (exit $($p.ExitCode))" }
exit $p.ExitCode