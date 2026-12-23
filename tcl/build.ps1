# =============================================================================
# build.ps1 -- compiles lingofuse_tcl.c + lf_bridge.c into lf_bridge_tcl.dll
# (Tcl 9 extension, statically linked to the Tcl stub library so it loads into
# any Tcl 9.0+ interpreter).
# =============================================================================
param([string]$TclPath, [string]$TclSrc, [string]$RuntimeDir)
. (Join-Path $PSScriptRoot '_lf_env.ps1')
Write-LfHeader 'LingoFuse Tcl binding -- build'
Initialize-LfTempDirs
$tclsh = Resolve-LfTclsh $TclPath
$src = Resolve-LfTclSrc $TclSrc
if ($src -and -not $TclSrc) {
    # prefer the source tree that produced the resolved tclsh, if any
    $rel = Split-Path (Split-Path (Split-Path $tclsh -Parent) -Parent) -Parent
}
$vc = Resolve-LfVcVars
$lib = Resolve-LfTclLib $src $tclsh
$rt = Resolve-LfRuntimeDir $RuntimeDir
if (-not $tclsh) { Write-LfFail 'tclsh91.exe not found (build Tcl 9 from source or set LF_TCLSH)'; exit 1 }
if (-not $src)   { Write-LfFail 'Tcl 9 source tree (tcl.h) not found (set LF_TCLSRC)'; exit 1 }
if (-not $vc)    { Write-LfFail 'vcvars64.bat (Visual Studio 2022) not found'; exit 1 }
if (-not $lib)   { Write-LfFail 'tclstub.lib not found beside tclsh or under <tclsrc>\win'; exit 1 }
if (-not $rt)    { Write-LfFail 'LingoFuse64.dll runtime directory not found'; exit 1 }
Write-LfInfo "tclsh : $tclsh"
Write-LfInfo "tclsrc: $src"
Write-LfInfo "stubs : $lib"
$cfile = Join-Path $LfRoot 'lingofuse\lingofuse_tcl.c'
$bfile = Join-Path $LfRoot 'lingofuse\lf_bridge.c'
$out   = Join-Path $LfBuildDir $LfOutDll
$log   = Join-Path $LfLogDir 'build.log'
$cmd = "call `"$vc`" >nul && cd /d `"$LfBuildDir`" && cl /nologo /O2 /LD /DUSE_TCL_STUBS /I `"$src\generic`" /I `"$src\win`" /I `"$LfRoot\lingofuse`" `"$cfile`" `"$bfile`" /link /LIBPATH:`"$lib`" tclstub.lib advapi32.lib ws2_32.lib /OUT:`"$out`""
$o = cmd /c $cmd 2>&1
$o | Set-Content -LiteralPath $log -Encoding UTF8
if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $out)) { $o | Select-Object -Last 8 | ForEach-Object { Write-Host $_ }; Write-LfFail 'build failed (see logs\build.log)'; exit 1 }
Copy-Item -LiteralPath $out -Destination (Join-Path $LfBuildDir 'lf_bridge.dll') -Force
Write-LfOk "built $out ($((Get-Item -LiteralPath $out).Length) bytes)"
exit 0