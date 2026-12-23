# check_env.ps1 -- verifies the toolchain needed to build and test the Perl binding.
. (Join-Path $PSScriptRoot '_lf_env.ps1')
Write-LfHeader 'LingoFuse Perl binding -- environment check'
$ok = $true
Write-LfInfo 'toolchain: Strawberry Perl 5.40.5.1 portable (D:\Temp\lf\toolchains\perl\perl\bin\perl.exe; add perl\c\bin and perl\bin to PATH)'
if (-not (Test-Path -LiteralPath 'X:\LingoFuse\Binary\LingoFuse64.dll')) { Write-LfFail 'LingoFuse64.dll runtime not found'; $ok = $false } else { Write-LfOk 'runtime present' }
if (-not (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'lingofuse\lingofuse.pm'))) { Write-LfFail 'binding source missing'; $ok = $false } else { Write-LfOk 'binding source present' }
if (-not (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'tests\test_unit.pl'))) { Write-LfFail 'unit test missing'; $ok = $false } else { Write-LfOk 'unit test present' }
if ($ok) { Write-LfOk 'environment ready (run build.ps1 then test.ps1)'; exit 0 } else { Write-LfFail 'environment incomplete'; exit 1 }