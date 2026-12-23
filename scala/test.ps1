# =============================================================================
# test.ps1 -- runs the Scala unit tests (class TestUnit).
# =============================================================================
param([string]$ScalaHome, [string]$JnaJar, [string]$RuntimeDir)
. (Join-Path $PSScriptRoot '_lf_env.ps1')
Write-LfHeader 'LingoFuse Scala binding -- unit tests'
if ($ScalaHome) { $script:LfScalaHome = $ScalaHome }
if ($JnaJar) { $script:LfJnaJar = $JnaJar }
$java = Resolve-LfJava
$rt = Resolve-LfRuntimeDir $RuntimeDir
$classes = Join-Path $LfBuildDir 'classes'
if (-not (Test-Path -LiteralPath (Join-Path $classes 'TestUnit.class'))) { Write-LfFail 'classes not built (run build.ps1 first)'; exit 1 }
$jnaLocal = Join-Path $LfBuildDir 'jna-5.17.0.jar'
$cp = "$classes;" + (Get-LfScalaClasspath $jnaLocal)
$env:LF_BRIDGE = Join-Path $LfBuildDir 'lf_bridge.dll'
$env:LF_RUNTIME = $rt
$out = Join-Path $LfLogDir 'test_unit.out.txt'
$err = Join-Path $LfLogDir 'test_unit.err.txt'
$p = Start-Process -FilePath $java -ArgumentList @('-cp', "`"$cp`"", 'TestUnit') -WorkingDirectory $LfBuildDir -NoNewWindow -PassThru -Wait -RedirectStandardOutput $out -RedirectStandardError $err
if (Test-Path -LiteralPath $out) { Get-Content -LiteralPath $out | ForEach-Object { Write-Host $_ } }
if ((Test-Path -LiteralPath $err) -and (Get-Item -LiteralPath $err).Length -gt 0) { Get-Content -LiteralPath $err | ForEach-Object { Write-Host $_ } }
if ($p.ExitCode -eq 0) { Write-LfOk 'test_unit passed (exit 0)' } else { Write-LfFail "test_unit failed (exit $($p.ExitCode))" }
exit $p.ExitCode