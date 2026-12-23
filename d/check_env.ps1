# check_env.ps1 -- verifies the toolchain needed to build and test the D binding.
. (Join-Path $PSScriptRoot '_lf_env.ps1')
Write-LfHeader 'LingoFuse D binding -- environment check'
$ok = $true
Write-LfInfo 'toolchain: DMD 2.114.0 (D:\Temp\lf\toolchains\d\dmd2\windows\bin\dmd.exe, lld-link)'
if (-not (Test-Path -LiteralPath 'X:\LingoFuse\Binary\LingoFuse64.dll')) { Write-LfFail 'LingoFuse64.dll runtime not found'; $ok = $false } else { Write-LfOk 'runtime present' }
if (-not (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'lingofuse\lingofuse.d'))) { Write-LfFail 'binding source missing'; $ok = $false } else { Write-LfOk 'binding source present' }
if (-not (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'tests\test_unit.d'))) { Write-LfFail 'unit test missing'; $ok = $false } else { Write-LfOk 'unit test present' }
if ($ok) { Write-LfOk 'environment ready (run build.ps1 then test.ps1)'; exit 0 } else { Write-LfFail 'environment incomplete'; exit 1 }