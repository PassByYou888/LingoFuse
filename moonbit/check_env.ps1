# =============================================================================
# check_env.ps1 -- verify prerequisites for the MoonBit LingoFuse binding.
#
# Checks:
#   - moon.exe and its MOON_HOME (core library present)
#   - native C linker availability (MoonBit uses the MSVC toolchain on Windows)
#   - LingoFuse64.dll runtime and its sibling DLLs
# Exit code 0 when everything required is available.
# =============================================================================
param(
    [string]$MoonPath,
    [string]$BinaryDir
)

. (Join-Path $PSScriptRoot '_lf_env.ps1')

Write-LfHeader 'LingoFuse / MoonBit binding -- environment check'
$failed = 0

$moon = Resolve-LfMoon -MoonPath $MoonPath
if ($moon) {
    Write-LfOk "moon.exe: $moon"
    $ver = (& $moon version 2>&1 | Out-String).Trim()
    if ($LASTEXITCODE -eq 0 -and $ver) { Write-LfOk "moon version: $ver" } else { Write-LfFail 'moon version failed'; $failed++ }
} else {
    Write-LfFail 'moon.exe not found (pass -MoonPath or set LF_MOON)'
    $failed++
}

$home2 = Resolve-LfMoonHome -MoonExe $moon
if ($home2) {
    Write-LfOk "MOON_HOME: $home2"
    if (Test-Path -LiteralPath (Join-Path $home2 'lib\core') -PathType Container) {
        Write-LfOk 'MoonBit core library present'
    } else {
        Write-LfFail 'MoonBit core library missing (lib\core)'; $failed++
    }
    if (Test-Path -LiteralPath (Join-Path $home2 'lib\libmoonbitrun.o') -PathType Leaf) {
        Write-LfOk 'native runtime object (libmoonbitrun.o) present'
    } else {
        Write-LfWarn 'libmoonbitrun.o not found next to toolchain; native linking may fail'
    }
} else {
    Write-LfFail 'MoonBit installation root not found (set MOON_HOME)'
    $failed++
}

# Native linking on Windows needs a C compiler toolchain (MSVC cl/link or clang).
$cl = Get-Command cl.exe -ErrorAction SilentlyContinue
$link = Get-Command link.exe -ErrorAction SilentlyContinue
if ($cl -or $link) {
    Write-LfOk "native linker available ($(if ($cl) { $cl.Source } else { $link.Source }))"
} else {
    Write-LfWarn 'cl.exe/link.exe not on PATH; moon usually locates Visual Studio itself via vswhere'
}

$rt = Resolve-LfRuntimeDir -BinaryDir $BinaryDir
if ($rt) {
    Write-LfOk "runtime directory: $rt"
    foreach ($n in @($LfDllName) + $LfAuxDlls) {
        if (Test-Path -LiteralPath (Join-Path $rt $n) -PathType Leaf) { Write-LfOk "found $n" }
        else { Write-LfFail "missing $n in $rt"; $failed++ }
    }
} else {
    Write-LfFail "$LfDllName not found (pass -BinaryDir or set LF_RUNTIME)"
    $failed++
}

if ($failed -eq 0) {
    Write-LfHeader 'Environment check PASSED'
    exit 0
} else {
    Write-LfHeader "Environment check FAILED ($failed issue(s))"
    exit 1
}