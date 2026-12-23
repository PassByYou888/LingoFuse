# check_env.ps1 -- verifies the Cangjie toolchain.
$ErrorActionPreference = 'Continue'
. (Join-Path $PSScriptRoot '_lf_env.ps1')
Write-LfHeader 'LingoFuse Cangjie binding -- environment check'
$ok = $true
$home2 = Resolve-LfCangjieHome
if ($home2) { $cjc = Join-Path $home2 'bin\cjc.exe'; Write-LfOk "cjc    : $cjc"; Set-LfCangjieEnv $home2; (& $cjc --version 2>&1 | Select-Object -First 2) | ForEach-Object { Write-LfOk $_ } } else { Write-LfFail 'CANGJIE_HOME (bin\cjc.exe) not found'; $ok = $false }
$gcc = Resolve-LfGcc; if ($gcc) { Write-LfOk "gcc    : $gcc" } else { Write-LfFail 'MinGW gcc not found'; $ok = $false }
$rt = Resolve-LfRuntimeDir; if ($rt) { Write-LfOk "runtime: $rt" } else { Write-LfFail 'LingoFuse64.dll runtime not found'; $ok = $false }
if ($ok) { Write-LfOk 'environment ready'; exit 0 } else { Write-LfFail 'environment incomplete'; exit 1 }