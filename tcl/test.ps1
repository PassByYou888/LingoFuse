# =============================================================================
# test.ps1 -- runs tests\test_unit.tcl against the built extension.
# =============================================================================
param([string]$TclPath, [string]$RuntimeDir)
. (Join-Path $PSScriptRoot '_lf_env.ps1')
Write-LfHeader 'LingoFuse Tcl binding -- unit tests'
$tclsh = Resolve-LfTclsh $TclPath
$dll = Join-Path $LfBuildDir $LfOutDll
$rt = Resolve-LfRuntimeDir $RuntimeDir
if (-not $tclsh) { Write-LfFail 'tclsh91.exe not found'; exit 1 }
if (-not (Test-Path -LiteralPath $dll)) { Write-LfFail "missing $dll (run build.ps1 first)"; exit 1 }
$env:LF_BRIDGE = ($dll -replace '\\', '/')
$env:LF_RUNTIME = ($rt -replace '\\', '/')
$test = Join-Path $LfRoot 'tests\test_unit.tcl'
$out = Join-Path $LfLogDir 'test_unit.out.txt'
$err = Join-Path $LfLogDir 'test_unit.err.txt'
$p = Start-Process -FilePath $tclsh -ArgumentList @("`"$test`"") -NoNewWindow -PassThru -Wait -RedirectStandardOutput $out -RedirectStandardError $err
if (Test-Path -LiteralPath $out) { Get-Content -LiteralPath $out -Encoding UTF8 | ForEach-Object { Write-Host $_ } }
if ($p.ExitCode -eq 0) { Write-LfOk 'test_unit passed (exit 0)' } else { Write-LfFail "test_unit failed (exit $($p.ExitCode))" }
exit $p.ExitCode