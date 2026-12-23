# check_env.ps1 -- verifies the Crystal toolchain.
$ErrorActionPreference = 'Continue'
. (Join-Path $PSScriptRoot '_lf_env.ps1')
Write-LfHeader 'LingoFuse Crystal binding -- environment check'
$ok = $true
$cr = Resolve-LfCrystal; if ($cr) { Write-LfOk "crystal: $cr"; & $cr --version 2>&1 | Select-Object -First 1 | ForEach-Object { Write-LfOk $_ } } else { Write-LfFail 'crystal.exe not found'; $ok = $false }
$gcc = Resolve-LfGcc; if ($gcc) { Write-LfOk "gcc    : $gcc" } else { Write-LfFail 'MinGW gcc not found'; $ok = $false }
$vc = Resolve-LfVcVars; if ($vc) { Write-LfOk "vcvars : $vc" } else { Write-LfFail 'vcvars64.bat not found'; $ok = $false }
$rt = Resolve-LfRuntimeDir; if ($rt) { Write-LfOk "runtime: $rt" } else { Write-LfFail 'LingoFuse64.dll runtime not found'; $ok = $false }
if ($ok) { Write-LfOk 'environment ready'; exit 0 } else { Write-LfFail 'environment incomplete'; exit 1 }