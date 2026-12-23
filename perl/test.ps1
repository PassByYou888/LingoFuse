# =============================================================================
# test.ps1 -- runs the Perl unit tests (tests\test_unit.pl).
# =============================================================================
param([string]$PerlPath, [string]$RuntimeDir)
. (Join-Path $PSScriptRoot '_lf_env.ps1')
Write-LfHeader 'LingoFuse Perl binding -- unit tests'
$perl = Resolve-LfPerl $PerlPath
$rt = Resolve-LfRuntimeDir $RuntimeDir
$bridge = Join-Path $LfBuildDir 'lf_bridge.dll'
if (-not $perl) { Write-LfFail 'perl.exe not found'; exit 1 }
if (-not (Test-Path -LiteralPath $bridge)) { Write-LfFail "missing $bridge (run build.ps1 first)"; exit 1 }
$perlRoot = Split-Path (Split-Path (Split-Path $perl -Parent) -Parent) -Parent
$env:PATH = (Join-Path $perlRoot 'c\bin') + ';' + (Split-Path $perl -Parent) + ';' + $env:PATH
$env:LF_BRIDGE = $bridge
$env:LF_RUNTIME = $rt
$test = Join-Path $LfRoot 'tests\test_unit.pl'
$out = Join-Path $LfLogDir 'test_unit.out.txt'
$err = Join-Path $LfLogDir 'test_unit.err.txt'
$p = Start-Process -FilePath $perl -ArgumentList @("`"$test`"") -NoNewWindow -PassThru -Wait -RedirectStandardOutput $out -RedirectStandardError $err
if (Test-Path -LiteralPath $out) { Get-Content -LiteralPath $out -Encoding UTF8 | ForEach-Object { Write-Host $_ } }
if ((Test-Path -LiteralPath $err) -and (Get-Item -LiteralPath $err).Length -gt 0) { Get-Content -LiteralPath $err -Encoding UTF8 | Select-Object -First 6 | ForEach-Object { Write-Host $_ } }
if ($p.ExitCode -eq 0) { Write-LfOk 'test_unit passed (exit 0)' } else { Write-LfFail "test_unit failed (exit $($p.ExitCode))" }
exit $p.ExitCode