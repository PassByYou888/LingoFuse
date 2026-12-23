# =============================================================================
# build.ps1 -- builds lf_bridge.dll for the Perl LingoFuse binding.
# =============================================================================
param([string]$GccPath, [string]$RuntimeDir)
. (Join-Path $PSScriptRoot '_lf_env.ps1')
Write-LfHeader 'LingoFuse Perl binding -- build'
Initialize-LfTempDirs
$gcc = if ($GccPath) { $GccPath } else { Resolve-LfGcc }
$rt = Resolve-LfRuntimeDir $RuntimeDir
$perl = Resolve-LfPerl
if (-not $gcc) { Write-LfFail 'gcc.exe (MinGW-w64) not found'; exit 1 }
if (-not $rt) { Write-LfFail 'LingoFuse64.dll runtime directory not found'; exit 1 }
if (-not $perl) { Write-LfFail 'perl.exe (Strawberry Perl) not found'; exit 1 }
Write-LfInfo "perl   : $perl"
Write-LfInfo "runtime: $rt"
if ((Build-LfBridgeDll $gcc) -ne 0) { Write-LfFail 'lf_bridge.dll build failed'; exit 1 }
# Verify FFI::Platypus is loadable (Strawberry portable needs c\bin and perl\bin on PATH).
$perlRoot = Split-Path (Split-Path (Split-Path $perl -Parent) -Parent) -Parent
$env:PATH = (Join-Path $perlRoot 'c\bin') + ';' + (Split-Path $perl -Parent) + ';' + $env:PATH
$chk = & $perl -MFFI::Platypus -e "print $FFI::Platypus::VERSION" 2>&1
if ($LASTEXITCODE -ne 0) { Write-LfFail "FFI::Platypus not loadable: $chk"; exit 1 }
Write-LfOk "FFI::Platypus $chk available; built $(Join-Path $LfBuildDir 'lf_bridge.dll')"
exit 0