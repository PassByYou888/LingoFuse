# =============================================================================
# check_env.ps1 -- verifies the toolchain needed to build and test this binding.
# =============================================================================
param()
. (Join-Path $PSScriptRoot '_lf_env.ps1')
Write-LfHeader 'LingoFuse Tcl binding -- environment check'
$ok = $true
$tclsh = Resolve-LfTclsh; if ($tclsh) { Write-LfOk "tclsh : $tclsh" } else { Write-LfFail 'tclsh91.exe not found (build Tcl 9 from source or set LF_TCLSH)'; $ok = $false }
$src = Resolve-LfTclSrc;   if ($src)   { Write-LfOk "tclsrc: $src" } else { Write-LfFail 'Tcl 9 source (generic\tcl.h) not found (set LF_TCLSRC)'; $ok = $false }
$vc = Resolve-LfVcVars;    if ($vc)    { Write-LfOk "vcvars: $vc" } else { Write-LfFail 'vcvars64.bat not found'; $ok = $false }
$lib = Resolve-LfTclLib $src $tclsh; if ($lib) { Write-LfOk "stubs : $lib" } else { Write-LfFail 'tclstub.lib not found'; $ok = $false }
$rt = Resolve-LfRuntimeDir; if ($rt) { Write-LfOk "runtime: $rt" } else { Write-LfFail 'LingoFuse64.dll runtime directory not found'; $ok = $false }
if ($tclsh) { $v = & $tclsh -c 'puts [info patchlevel]' 2>&1; if ($LASTEXITCODE -eq 0) { Write-LfOk "tcl patchlevel: $v" } else { Write-LfFail 'tclsh failed to start'; $ok = $false } }
if ($ok) { Write-LfOk 'environment ready'; exit 0 } else { Write-LfFail 'environment incomplete'; exit 1 }