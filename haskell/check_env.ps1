# check_env.ps1 -- verifies the GHC toolchain.
$ErrorActionPreference = 'Continue'
. (Join-Path $PSScriptRoot '_lf_env.ps1')
Write-LfHeader 'LingoFuse Haskell binding -- environment check'
$ok = $true
$ghc = Resolve-LfGhc
if ($ghc) { Write-LfOk "ghc    : $ghc"; (& $ghc --numeric-version 2>&1 | Select-Object -First 1) | ForEach-Object { Write-LfOk "GHC $_" } } else { Write-LfFail 'ghc.exe not found'; $ok = $false }
$gcc = Resolve-LfGcc; if ($gcc) { Write-LfOk "gcc    : $gcc" } else { Write-LfFail 'MinGW gcc not found'; $ok = $false }
$rt = Resolve-LfRuntimeDir; if ($rt) { Write-LfOk "runtime: $rt" } else { Write-LfFail 'LingoFuse64.dll runtime not found'; $ok = $false }
if ($ok) { Write-LfOk 'environment ready'; exit 0 } else { Write-LfFail 'environment incomplete'; exit 1 }