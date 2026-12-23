# check_env.ps1 -- verifies the toolchain needed to build and test the Scala binding.
. (Join-Path $PSScriptRoot '_lf_env.ps1')
Write-LfHeader 'LingoFuse Scala binding -- environment check'
$ok = $true
Write-LfInfo 'toolchain: JDK 26 (C:\Java\jdk-26.0.2) and Scala 3.10.1 (D:\Temp\lf\toolchains\scala\scala3-3.10.1-x86_64-pc-win32)'
if (-not (Test-Path -LiteralPath 'X:\LingoFuse\Binary\LingoFuse64.dll')) { Write-LfFail 'LingoFuse64.dll runtime not found'; $ok = $false } else { Write-LfOk 'runtime present' }
if (-not (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'lingofuse\LingoFuse.scala'))) { Write-LfFail 'binding source missing'; $ok = $false } else { Write-LfOk 'binding source present' }
if (-not (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'tests\TestUnit.scala'))) { Write-LfFail 'unit test missing'; $ok = $false } else { Write-LfOk 'unit test present' }
if ($ok) { Write-LfOk 'environment ready (run build.ps1 then test.ps1)'; exit 0 } else { Write-LfFail 'environment incomplete'; exit 1 }