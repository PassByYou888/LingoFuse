#Requires -Version 5.1
<#
.SYNOPSIS
    Environment diagnostic for the LingoFuse Elixir binding.

.DESCRIPTION
    Collects a snapshot of everything this binding needs to build, load and
    test itself, and prints it as a report:

        1.  Host                 OS, architecture, PowerShell runtime
        2.  Elixir toolchain     elixir / mix / iex, versions, mix.exs floor
        3.  Erlang / OTP         erl, OTP release, ERTS include directory
        4.  C compiler           LINGOFUSE_CC, clang, gcc, cl
        5.  LingoFuse runtime    LingoFuse64.dll and its IPC / allocator deps
        6.  Project layout       mix.exs, lib/, c_src/, nif/, test/, scripts
        7.  Sources              file counts per directory
        8.  NIF build state      artefact, staleness against c_src/, PE header
        9.  Interop toolchain    python, lazbuild, sibling py binding
        10. Environment vars     LINGOFUSE_*, MIX_ENV, TEMP
        11. Working dirs         temp/, _build/, stale mix_lock directories
        12. Summary              counts and verdict

    Every check is independent: a failure in one section never stops the
    others. The script always exits with code 0 - it is a diagnostic tool, not
    a pass/fail gate. Use build.ps1 / test.ps1 when you want a gate.

    The report is printed to the console and saved to
    temp/check_env_report.txt by default, so it can be pasted into an issue or
    a chat without further context.

.PARAMETER ReportPath
    Where to write the report. A relative path resolves against the directory
    that contains this script (never against the caller's working directory),
    so the binding can be copied anywhere and run from anywhere. Defaults to
    temp/check_env_report.txt next to this script.

.PARAMETER NoSave
    Do not write the report file; print to the console only.

.PARAMETER Quiet
    Suppress console output; only write the report file.

.EXAMPLE
    .\check_env.ps1
    Print the full report and save it to temp/check_env_report.txt.

.EXAMPLE
    .\check_env.ps1 -NoSave
    Print only, nothing is written to disk.

.EXAMPLE
    .\check_env.ps1 -ReportPath ..\env-elixir.txt -Quiet
    Save the report somewhere else without printing it.
#>

[CmdletBinding()]
param(
    [string]$ReportPath,
    [switch]$NoSave,
    [switch]$Quiet
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

# ============================================================================
# Paths
# ============================================================================

$ScriptDir = $PSScriptRoot
$BinaryDir = Join-Path (Split-Path -Parent $ScriptDir) 'Binary'
$TempDir = Join-Path $ScriptDir 'temp'
$BuildDir = Join-Path $ScriptDir '_build'
$NifDir = Join-Path $ScriptDir 'nif'

if ([string]::IsNullOrWhiteSpace($ReportPath)) {
    $ReportPath = Join-Path $TempDir 'check_env_report.txt'
}

# ============================================================================
# Report buffer and output helpers
# ============================================================================

$script:ReportLines = New-Object System.Collections.Generic.List[string]
$script:CountOk = 0
$script:CountWarn = 0
$script:CountFail = 0
$script:CountSkip = 0

function Emit {
    param(
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text,
        [System.ConsoleColor]$Color = [System.ConsoleColor]::Gray
    )
    [void]$script:ReportLines.Add($Text)
    if (-not $Quiet) {
        Write-Host $Text -ForegroundColor $Color
    }
}

function Section {
    param([Parameter(Mandatory = $true)][string]$Title)
    Emit ''
    Emit ('=' * 72) -Color Cyan
    Emit ('  ' + $Title) -Color Cyan
    Emit ('=' * 72) -Color Cyan
}

function Info {
    param([Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text)
    Emit ('         ' + $Text)
}

function Ok {
    param([Parameter(Mandatory = $true)][string]$Text)
    Emit ('  [OK]   ' + $Text) -Color Green
    $script:CountOk++
}

function Warn {
    param([Parameter(Mandatory = $true)][string]$Text)
    Emit ('  [WARN] ' + $Text) -Color Yellow
    $script:CountWarn++
}

function Fail {
    param([Parameter(Mandatory = $true)][string]$Text)
    Emit ('  [FAIL] ' + $Text) -Color Red
    $script:CountFail++
}

function Skip {
    param([Parameter(Mandatory = $true)][string]$Text)
    Emit ('  [SKIP] ' + $Text) -Color DarkGray
    $script:CountSkip++
}

# ============================================================================
# Utilities
# ============================================================================

function Get-CommandPath {
    param([Parameter(Mandatory = $true)][string]$Name)
    $cmd = Get-Command $Name -ErrorAction SilentlyContinue
    if ($null -eq $cmd) { return $null }
    return $cmd.Source
}

function Invoke-Capture {
    param(
        [Parameter(Mandatory = $true)][string]$Exe,
        [Parameter(Mandatory = $true)][string[]]$Arguments
    )
    try {
        $out = & $Exe @Arguments 2>&1 | Out-String
        return $out.Trim()
    } catch {
        return $null
    }
}

function Get-FirstNonEmptyLine {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return $null }
    $lines = @($Text -split "`r?`n" | Where-Object { $_.Trim() -ne '' })
    if ($lines.Count -eq 0) { return $null }
    return $lines[0].Trim()
}

function Get-LastNonEmptyLine {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return $null }
    $lines = @($Text -split "`r?`n" | Where-Object { $_.Trim() -ne '' })
    if ($lines.Count -eq 0) { return $null }
    return $lines[$lines.Count - 1].Trim()
}

function Format-FileEntry {
    param([Parameter(Mandatory = $true)][string]$Path)
    try {
        $item = Get-Item -LiteralPath $Path -ErrorAction Stop
        return ('{0}  ({1} bytes, {2:yyyy-MM-dd HH:mm:ss})' -f $item.FullName, $item.Length, $item.LastWriteTime)
    } catch {
        return $Path
    }
}

# Searches every directory on PATH for the given file names, de-duplicated by
# directory (a PATH that lists the same directory twice is not interesting).
function Test-FileInPathDirs {
    param([Parameter(Mandatory = $true)][string[]]$FileNames)
    $hits = New-Object System.Collections.Generic.List[string]
    $seenDirs = New-Object System.Collections.Generic.HashSet[string]
    $pathValue = $env:PATH
    if ([string]::IsNullOrWhiteSpace($pathValue)) { return $hits }
    foreach ($dir in ($pathValue -split ';')) {
        $trimmed = $dir.Trim()
        if ($trimmed -eq '') { continue }
        if (-not (Test-Path -Path $trimmed -PathType Container)) { continue }
        [void]$seenDirs.Add($trimmed.ToLowerInvariant())
    }
    foreach ($dir in $seenDirs) {
        foreach ($name in $FileNames) {
            $candidate = Join-Path $dir $name
            if (Test-Path -Path $candidate -PathType Leaf) {
                [void]$hits.Add($candidate)
            }
        }
    }
    return $hits
}

# Reads the first bytes of a Windows binary and reports the PE machine type.
# Cheap sanity check: catches a 32-bit DLL or a truncated download without
# loading anything into this process.
function Get-PeMachine {
    param([Parameter(Mandatory = $true)][string]$Path)
    try {
        $bytes = [System.IO.File]::ReadAllBytes($Path)
    } catch {
        return $null
    }
    if ($bytes.Length -lt 0x40) { return 'too short' }
    if ($bytes[0] -ne 0x4D -or $bytes[1] -ne 0x5A) { return 'not a PE file (no MZ header)' }
    $peOffset = [BitConverter]::ToInt32($bytes, 0x3C)
    if ($peOffset -le 0 -or ($peOffset + 6) -ge $bytes.Length) { return 'truncated PE header' }
    if ($bytes[$peOffset] -ne 0x50 -or $bytes[$peOffset + 1] -ne 0x45) { return 'not a PE file (no PE signature)' }
    $machine = [BitConverter]::ToUInt16($bytes, $peOffset + 4)
    switch ($machine) {
        0x8664 { return 'PE32+ x86-64' }
        0x014C { return 'PE32 x86 (32-bit: will not load into a 64-bit BEAM)' }
        0xAA64 { return 'PE32+ ARM64' }
        default { return ('PE machine 0x{0:X4}' -f $machine) }
    }
}

# Cheap content check: the binding expects a handful of well known export
# names and this build is known not to export LF_Get_Self_UID. Reading the
# strings avoids depending on dumpbin being installed.
function Test-BinaryContainsAscii {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Needle
    )
    try {
        $text = [System.Text.Encoding]::ASCII.GetString([System.IO.File]::ReadAllBytes($Path))
        return $text.Contains($Needle)
    } catch {
        return $false
    }
}

$stamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'

Emit ''
Emit ('LingoFuse Elixir binding - environment check')
Emit ('generated {0}' -f $stamp)
Emit ('script    {0}' -f $ScriptDir)

# ============================================================================
# 1. Host
# ============================================================================

Section '1. Host'

try {
    $os = [System.Environment]::OSVersion
    Info ('OS              : ' + $os.VersionString)
} catch {
    Info 'OS              : (could not query)'
}
Info ('Architecture    : ' + $env:PROCESSOR_ARCHITECTURE)
Info ('PSVersion       : ' + $PSVersionTable.PSVersion.ToString())
Info ('64-bit process  : ' + [System.Environment]::Is64BitProcess)
Info ('Machine         : ' + $env:COMPUTERNAME)
Info ('User            : ' + $env:USERNAME)

if ([System.Environment]::Is64BitProcess -and $env:PROCESSOR_ARCHITECTURE -eq 'AMD64') {
    Ok 'host is 64-bit, matching the 64-bit LingoFuse runtime and NIF'
} else {
    Warn 'host is not x86-64; the prebuilt LingoFuse runtime in Binary/ is 64-bit'
}

# ============================================================================
# 2. Elixir toolchain
# ============================================================================

Section '2. Elixir toolchain'

$elixirPath = Get-CommandPath -Name 'elixir'
$mixPath = Get-CommandPath -Name 'mix'
$iexPath = Get-CommandPath -Name 'iex'

if ($null -eq $elixirPath) {
    Fail 'elixir is not on PATH'
    Info 'Install Elixir 1.15 or later and add its bin directory to PATH.'
} else {
    Ok ('elixir found at ' + $elixirPath)
    $elixirVersion = Invoke-Capture -Exe $elixirPath -Arguments @('--version')
    if (-not [string]::IsNullOrWhiteSpace($elixirVersion)) {
        $first = Get-FirstNonEmptyLine -Text $elixirVersion
        $last = Get-LastNonEmptyLine -Text $elixirVersion
        if ($null -ne $first) { Info ('otp banner      : ' + $first) }
        if ($null -ne $last) { Info ('elixir banner   : ' + $last) }

        if ($last -match 'Elixir\s+(\d+)\.(\d+)') {
            $major = [int]$Matches[1]
            $minor = [int]$Matches[2]
            if ($major -gt 1 -or ($major -eq 1 -and $minor -ge 15)) {
                Ok ('Elixir {0}.{1} satisfies the "~> 1.15" floor in mix.exs' -f $major, $minor)
            } else {
                Fail ('Elixir {0}.{1} is older than the "~> 1.15" requirement in mix.exs' -f $major, $minor)
            }
        } else {
            Warn 'could not parse the Elixir version from elixir --version'
        }
    } else {
        Warn 'elixir --version produced no output'
    }
}

if ($null -eq $mixPath) {
    Fail 'mix is not on PATH (it ships with Elixir; fix the PATH entry)'
} else {
    Ok ('mix found at ' + $mixPath)
}

if ([string]::IsNullOrWhiteSpace($iexPath)) {
    Info 'iex             : not resolvable (optional, only needed for interactive work)'
} else {
    Info ('iex             : ' + $iexPath)
}

# ============================================================================
# 3. Erlang / OTP
# ============================================================================

Section '3. Erlang / OTP'

$erlPath = Get-CommandPath -Name 'erl'
if ($null -eq $erlPath) {
    Fail 'erl is not on PATH'
    Info 'Install Erlang/OTP and add its bin directory to PATH.'
} else {
    Ok ('erl found at ' + $erlPath)

    $otpRelease = Invoke-Capture -Exe $erlPath `
        -Arguments @('-noshell', '-eval', 'io:format("~s", [erlang:system_info(otp_release)]), halt().')
    if (-not [string]::IsNullOrWhiteSpace($otpRelease)) {
        Info ('OTP release     : ' + $otpRelease)
        $otpMajor = 0
        [void][int]::TryParse(($otpRelease -replace '[^0-9]', ''), [ref]$otpMajor)
        if ($otpMajor -ge 26) {
            Ok ('OTP ' + $otpRelease + ' is new enough for the NIF API in use')
        } else {
            Warn ('OTP ' + $otpRelease + ' is old; the NIF was written against OTP 26 or later APIs')
        }
    } else {
        Warn 'could not query erlang:system_info(otp_release)'
    }

    # The builder derives this directory from the running VM; a wrong or
    # missing one is the single most common reason a NIF build fails.
    $ertsQuery = Invoke-Capture -Exe $erlPath `
        -Arguments @('-noshell', '-eval', 'io:format("~s|~s", [code:root_dir(), erlang:system_info(version)]), halt().')
    if (-not [string]::IsNullOrWhiteSpace($ertsQuery) -and $ertsQuery.Contains('|')) {
        $parts = $ertsQuery.Split('|')
        $erlRoot = $parts[0].Trim()
        $ertsVer = $parts[1].Trim()
        Info ('ERL root        : ' + $erlRoot)
        Info ('erts version    : ' + $ertsVer)

        $ertsInclude = Join-Path (Join-Path $erlRoot ('erts-' + $ertsVer)) 'include'
        if (Test-Path -Path (Join-Path $ertsInclude 'erl_nif.h') -PathType Leaf) {
            Ok ('erl_nif.h found at ' + $ertsInclude)
        } else {
            Fail ('erl_nif.h missing under ' + $ertsInclude)
            Info 'The NIF cannot compile without it: reinstall Erlang/OTP.'
        }
    } else {
        Warn 'could not query code:root_dir() / system_info(version)'
    }

    if ($null -ne (Get-CommandPath -Name 'erlc')) {
        Info ('erlc            : ' + (Get-CommandPath -Name 'erlc'))
    } else {
        Info 'erlc            : not on PATH (not needed by this binding)'
    }
}

# ============================================================================
# 4. C compiler
# ============================================================================

Section '4. C compiler'

# Same order as LingoFuse.NifBuilder.find_compiler/0, so this section reports
# exactly the compiler the build will pick.
$ccCandidates = @()
if (-not [string]::IsNullOrWhiteSpace($env:LINGOFUSE_CC)) {
    $ccCandidates += @{ Name = $env:LINGOFUSE_CC; VersionArgs = @('--version'); Explicit = $true }
    Info ('LINGOFUSE_CC    : ' + $env:LINGOFUSE_CC)
} else {
    Info 'LINGOFUSE_CC    : (not set, using the auto detection below)'
}
$ccCandidates += @{ Name = 'clang'; VersionArgs = @('--version'); Explicit = $false }
$ccCandidates += @{ Name = 'gcc';   VersionArgs = @('--version'); Explicit = $false }
$ccCandidates += @{ Name = 'cl';    VersionArgs = @();            Explicit = $false }

$chosenCompiler = $null
$anyCompiler = $false
foreach ($candidate in $ccCandidates) {
    $resolved = Get-CommandPath -Name $candidate.Name
    if ($null -eq $resolved) {
        if ($candidate.Explicit) {
            Fail ('LINGOFUSE_CC="' + $candidate.Name + '" does not resolve to an executable')
        } else {
            Info ($candidate.Name.PadRight(15) + ' : not found')
        }
        continue
    }
    $anyCompiler = $true
    $versionText = $null
    if ($candidate.VersionArgs.Count -gt 0) {
        $versionText = Invoke-Capture -Exe $resolved -Arguments $candidate.VersionArgs
    }
    $versionLine = Get-FirstNonEmptyLine -Text $versionText
    Info ($candidate.Name.PadRight(15) + ' : ' + $resolved)
    if ($null -ne $versionLine) {
        Info (('').PadRight(15) + '   ' + $versionLine)
    }
    if ($null -eq $chosenCompiler) { $chosenCompiler = $resolved }
}

if ($null -ne $chosenCompiler) {
    Ok ('NIF build will use: ' + $chosenCompiler)
} elseif ($anyCompiler) {
    Warn 'a compiler exists but none is in the auto detection order used by the builder'
} else {
    Fail 'no C compiler found (set LINGOFUSE_CC, or install clang/gcc)'
    Info 'Without it, build.ps1 needs -SkipNif and only the Elixir side works.'
}

# ============================================================================
# 5. LingoFuse runtime library
# ============================================================================

Section '5. LingoFuse runtime library'

$runtimeNames = @('LingoFuse64.dll', 'liblingofuse.so', 'liblingofuse.dylib')
$localRuntime = Join-Path $BinaryDir 'LingoFuse64.dll'

$runtimeFound = $false
if (Test-Path -Path $localRuntime -PathType Leaf) {
    Ok ('local runtime: ' + (Format-FileEntry -Path $localRuntime))
    $machine = Get-PeMachine -Path $localRuntime
    if ($null -ne $machine) {
        if ($machine -like 'PE32+ x86-64*') {
            Ok ('architecture : ' + $machine)
        } else {
            Warn ('architecture : ' + $machine)
        }
    }
    foreach ($needle in @('LF_PrepareService', 'LF_Get_P2P_UID', 'LF_Sequenced_Notify')) {
        if (Test-BinaryContainsAscii -Path $localRuntime -Needle $needle) {
            Info ('symbol name  : ' + $needle + ' present')
        } else {
            Warn ('symbol name  : ' + $needle + ' NOT found in the binary')
        }
    }
    if (Test-BinaryContainsAscii -Path $localRuntime -Needle 'LF_Get_Self_UID') {
        Info 'LF_Get_Self_UID is exported: Framework.self_uid/0 can work'
    } else {
        Info 'LF_Get_Self_UID is not exported in this build: self_uid/0 returns nil'
        Info '(use the whoami pattern: the peer calls you, read request.uid)'
    }
    $runtimeFound = $true
} else {
    Warn ('no runtime next to the binding at ' + $localRuntime)
}

# The loader tries, in order: LINGOFUSE_LIB, LINGOFUSE_LIB_DIR, the directory
# that holds the NIF image, the current directory, then PATH (see
# c_src/lf_loader.c try_open_library). After copying the binding elsewhere,
# step 3 is the one that matters, so check it explicitly.
$nifSiblingRuntime = Join-Path $NifDir 'LingoFuse64.dll'
if (Test-Path -Path $nifSiblingRuntime -PathType Leaf) {
    Ok ('runtime beside the NIF: ' + (Format-FileEntry -Path $nifSiblingRuntime))
    $runtimeFound = $true
} else {
    Info 'runtime beside the NIF: not present (nif/LingoFuse64.dll)'
}

if (-not [string]::IsNullOrWhiteSpace($env:LINGOFUSE_LIB)) {
    if (Test-Path -Path $env:LINGOFUSE_LIB -PathType Leaf) {
        Ok ('LINGOFUSE_LIB points at ' + $env:LINGOFUSE_LIB)
        $runtimeFound = $true
    } else {
        Warn ('LINGOFUSE_LIB is set but does not exist: ' + $env:LINGOFUSE_LIB)
    }
}
if (-not [string]::IsNullOrWhiteSpace($env:LINGOFUSE_LIB_DIR)) {
    if (Test-Path -Path (Join-Path $env:LINGOFUSE_LIB_DIR 'LingoFuse64.dll') -PathType Leaf) {
        Ok ('LINGOFUSE_LIB_DIR contains the runtime: ' + $env:LINGOFUSE_LIB_DIR)
        $runtimeFound = $true
    } else {
        Warn ('LINGOFUSE_LIB_DIR is set but holds no LingoFuse64.dll: ' + $env:LINGOFUSE_LIB_DIR)
    }
}

Info ''
Info 'loader search order: LINGOFUSE_LIB -> LINGOFUSE_LIB_DIR -> nif/ -> cwd -> PATH'
if ($runtimeFound) {
    Ok 'at least one step of that order resolves, so the NIF can load'
} else {
    Warn 'none of those steps resolves yet: the NIF builds but will not load'
    Info 'Fix by copying LingoFuse64.dll (+ z_ipc_64.dll, mimalloc64.dll) into nif/,'
    Info 'or by setting LINGOFUSE_LIB, or by adding the Binary directory to PATH.'
}

$runtimeHits = @(Test-FileInPathDirs -FileNames $runtimeNames)
if ($runtimeHits.Count -eq 0) {
    if ($runtimeFound) {
        Info 'runtime on PATH : none (the loader can still use ../Binary)'
    } else {
        Fail 'no LingoFuse runtime found in ../Binary or on PATH'
        Info ('Searched file names: ' + ($runtimeNames -join ', '))
    }
} else {
    Ok ($runtimeHits.Count.ToString() + ' runtime file(s) found on PATH')
    foreach ($hit in $runtimeHits) { Info ('  ' + (Format-FileEntry -Path $hit)) }
}

$ipcNames = @('z_ipc_64.dll', 'libz_ipc.so')
$ipcHits = @(Test-FileInPathDirs -FileNames $ipcNames)
$localIpc = Join-Path $BinaryDir 'z_ipc_64.dll'
if ($ipcHits.Count -eq 0 -and -not (Test-Path -Path $localIpc -PathType Leaf)) {
    Warn 'no IPC dependency found (z_ipc_64.dll)'
    Info 'The LingoFuse runtime library links against it.'
} else {
    if (Test-Path -Path $localIpc -PathType Leaf) {
        Ok ('IPC dependency: ' + (Format-FileEntry -Path $localIpc))
    }
    if ($ipcHits.Count -gt 0) {
        Info ($ipcHits.Count.ToString() + ' IPC file(s) also found on PATH')
    }
}

$mimallocNames = @('mimalloc64.dll', 'libmimalloc.so')
$localMimalloc = Join-Path $BinaryDir 'mimalloc64.dll'
$mimHits = @(Test-FileInPathDirs -FileNames $mimallocNames)
if (Test-Path -Path $localMimalloc -PathType Leaf) {
    Info ('mimalloc       : ' + (Format-FileEntry -Path $localMimalloc))
} elseif ($mimHits.Count -gt 0) {
    Info ('mimalloc       : ' + $mimHits.Count.ToString() + ' file(s) on PATH')
} else {
    Info 'mimalloc       : not found (optional allocator)'
}

# ============================================================================
# 6. Project layout
# ============================================================================

Section '6. Project layout'

$layoutChecks = @(
    @{ Path = 'mix.exs';   Kind = 'file'; Required = $true;  Label = 'mix.exs' },
    @{ Path = 'lib';       Kind = 'dir';  Required = $true;  Label = 'lib/' },
    @{ Path = 'c_src';     Kind = 'dir';  Required = $true;  Label = 'c_src/' },
    @{ Path = 'test';      Kind = 'dir';  Required = $true;  Label = 'test/' },
    @{ Path = 'nif';       Kind = 'dir';  Required = $false; Label = 'nif/' },
    @{ Path = 'examples';  Kind = 'dir';  Required = $false; Label = 'examples/' },
    @{ Path = 'temp';      Kind = 'dir';  Required = $false; Label = 'temp/' },
    @{ Path = '_build';    Kind = 'dir';  Required = $false; Label = '_build/' },
    @{ Path = 'build.ps1'; Kind = 'file'; Required = $false; Label = 'build.ps1' },
    @{ Path = 'test.ps1';  Kind = 'file'; Required = $false; Label = 'test.ps1' },
    @{ Path = 'clean.ps1'; Kind = 'file'; Required = $false; Label = 'clean.ps1' }
)

foreach ($item in $layoutChecks) {
    $fullPath = Join-Path $ScriptDir $item.Path
    if (Test-Path -Path $fullPath) {
        Ok ($item.Label + ' present')
    } else {
        if ($item.Required) {
            Fail ($item.Label + ' missing')
        } else {
            Skip ($item.Label + ' not present (optional, created on demand)')
        }
    }
}

# ============================================================================
# 7. Sources
# ============================================================================

Section '7. Sources'

$libFiles  = @(Get-ChildItem -Path (Join-Path $ScriptDir 'lib')   -Filter '*.ex'  -File -Recurse -ErrorAction SilentlyContinue)
$testFiles = @(Get-ChildItem -Path (Join-Path $ScriptDir 'test')  -Filter '*.exs' -File -Recurse -ErrorAction SilentlyContinue)
$cFiles    = @(Get-ChildItem -Path (Join-Path $ScriptDir 'c_src') -Filter '*.c'   -File -ErrorAction SilentlyContinue)
$hFiles    = @(Get-ChildItem -Path (Join-Path $ScriptDir 'c_src') -Filter '*.h'   -File -ErrorAction SilentlyContinue)

Info ('lib/**/*.ex      : ' + $libFiles.Count)
foreach ($f in $libFiles) { Info ('                    ' + $f.Name) }
Info ('test/**/*.exs    : ' + $testFiles.Count)
Info ('c_src/*.c        : ' + $cFiles.Count)
foreach ($f in $cFiles) { Info ('                    ' + $f.Name) }
Info ('c_src/*.h        : ' + $hFiles.Count)
foreach ($f in $hFiles) { Info ('                    ' + $f.Name) }

if ($libFiles.Count -gt 0 -and $cFiles.Count -gt 0) {
    Ok 'both the Elixir side and the C side are present'
} else {
    Warn 'source tree looks incomplete (no lib/*.ex or no c_src/*.c)'
}

# ============================================================================
# 8. NIF build state
# ============================================================================

Section '8. NIF build state'

$nifCandidates = @(
    (Join-Path $NifDir 'lingofuse_nif.dll'),
    (Join-Path $NifDir 'lingofuse_nif.so')
)

$nifFound = $null
foreach ($candidate in $nifCandidates) {
    if (Test-Path -Path $candidate -PathType Leaf) {
        $nifFound = $candidate
        Ok ('NIF present: ' + (Format-FileEntry -Path $candidate))
    }
}

if ($null -eq $nifFound) {
    Warn 'no NIF binary under nif/'
    Info 'Run ".\build.ps1" (or "mix lingofuse.build_nif") to build it.'
} else {
    $machine = Get-PeMachine -Path $nifFound
    if ($null -ne $machine) {
        if ($machine -like 'PE32+*') {
            Ok ('architecture: ' + $machine)
        } else {
            Warn ('architecture: ' + $machine)
        }
    }

    # Same staleness rule as LingoFuse.NifBuilder.up_to_date?/0.
    $nifTime = (Get-Item -LiteralPath $nifFound).LastWriteTime
    $newestSource = $null
    $newestName = $null
    foreach ($pattern in @('*.c', '*.h')) {
        foreach ($f in @(Get-ChildItem -Path (Join-Path $ScriptDir 'c_src') -Filter $pattern -File -ErrorAction SilentlyContinue)) {
            if ($null -eq $newestSource -or $f.LastWriteTime -gt $newestSource) {
                $newestSource = $f.LastWriteTime
                $newestName = $f.Name
            }
        }
    }
    if ($null -ne $newestSource) {
        if ($newestSource -gt $nifTime) {
            Warn ('NIF is older than ' + $newestName + ': rebuild before trusting the result')
        } else {
            Ok ('NIF is newer than every c_src file (latest source: ' + $newestName + ')')
        }
    }

    $exportProbe = 'LF_Get_P2P_UID'
    if (Test-BinaryContainsAscii -Path $nifFound -Needle $exportProbe) {
        Ok ('NIF references ' + $exportProbe + ', so it was built against this ABI')
    } else {
        Warn ('NIF does not reference ' + $exportProbe + '; it may be stale or wrong')
    }
}

$ebinDir = Join-Path $BuildDir 'test\lib\lingofuse\ebin'
$beamFiles = @(Get-ChildItem -Path $ebinDir -Filter '*.beam' -File -ErrorAction SilentlyContinue)
if ($beamFiles.Count -gt 0) {
    Ok ('_build beam files: ' + $beamFiles.Count + ' (test env)')
} else {
    Skip '_build has no beam files yet (nothing has been compiled in the test env)'
}

# ============================================================================
# 9. Interop toolchain
# ============================================================================

Section '9. Interop toolchain'

$pythonPath = Get-CommandPath -Name 'python'
if ($null -eq $pythonPath) { $pythonPath = Get-CommandPath -Name 'python3' }
if ($null -eq $pythonPath) {
    Warn 'python not on PATH: the Python interop tests will fail'
} else {
    Ok ('python          : ' + $pythonPath)
    $pyVersion = Invoke-Capture -Exe $pythonPath -Arguments @('--version')
    $pyLine = Get-FirstNonEmptyLine -Text $pyVersion
    if ($null -ne $pyLine) { Info ('python version  : ' + $pyLine) }
}

$lazbuildPath = Get-CommandPath -Name 'lazbuild'
if ($null -eq $lazbuildPath) {
    Warn 'lazbuild not on PATH: the Pascal interop tests will fail'
} else {
    Ok ('lazbuild        : ' + $lazbuildPath)
    $lazVersion = Invoke-Capture -Exe $lazbuildPath -Arguments @('--version')
    $lazLine = Get-FirstNonEmptyLine -Text $lazVersion
    if ($null -ne $lazLine) { Info ('lazbuild version: ' + $lazLine) }
}

# The Python interop tests import the official binding from the sibling py/
# tree. A copy of this directory may not carry it, in which case those cases
# skip instead of failing - worth saying out loud rather than leaving the
# operator to wonder why five cases did not run.
$pyRootOverride = [System.Environment]::GetEnvironmentVariable('LINGOFUSE_PY_ROOT')
$repoParent = Split-Path -Parent $ScriptDir
$pySibling = Join-Path (Join-Path $repoParent 'py') 'lingofuse'
if ([string]::IsNullOrWhiteSpace($pyRootOverride)) {
    if (Test-Path -LiteralPath $pySibling -PathType Container) {
        Ok ('py binding      : ' + $pySibling)
    } else {
        Info 'py binding      : not beside this directory (copied checkout)'
        Info '                  the 5 Python interop cases will be skipped, the other 47 still run'
        Info '                  set LINGOFUSE_PY_ROOT to the directory holding lingofuse/ to run them'
    }
} else {
    $pyOverrideDir = Join-Path $pyRootOverride 'lingofuse'
    if (Test-Path -LiteralPath $pyOverrideDir -PathType Container) {
        Ok ('py binding      : ' + $pyOverrideDir + '  (LINGOFUSE_PY_ROOT)')
    } else {
        Warn ('LINGOFUSE_PY_ROOT is set but has no lingofuse/ inside: ' + $pyRootOverride)
    }
}

# ============================================================================
# 10. Environment variables
# ============================================================================

Section '10. Environment variables'

$knownVars = @(
    'LINGOFUSE_CC',
    'LINGOFUSE_LIB',
    'LINGOFUSE_LIB_DIR',
    'LINGOFUSE_SKIP_NIF',
    'LINGOFUSE_NIF_DEBUG',
    'LINGOFUSE_QUIET',
    'MIX_ENV',
    'ERL_ROOT',
    'ERTS_VER'
)

$anyVar = $false
foreach ($var in $knownVars) {
    $value = [System.Environment]::GetEnvironmentVariable($var)
    if ($null -ne $value) {
        Info ($var + ' = ' + $value)
        $anyVar = $true
    } else {
        Info ($var + ' = (unset)')
    }
}

if (-not [string]::IsNullOrWhiteSpace($env:TEMP)) {
    Info ('TEMP            : ' + $env:TEMP)
}
if (-not [string]::IsNullOrWhiteSpace($env:TMP) -and $env:TMP -ne $env:TEMP) {
    Info ('TMP             : ' + $env:TMP)
}

$pathEntries = @(($env:PATH -split ';') | Where-Object { $_ -ne '' })
Info ('PATH entries    : ' + $pathEntries.Count)

# ============================================================================
# 11. Working directories
# ============================================================================

Section '11. Working directories'

function Get-TreeFileCount {
    param([Parameter(Mandatory = $true)][string]$Root)
    if (-not (Test-Path -Path $Root)) { return -1 }
    return @(Get-ChildItem -Path $Root -Recurse -File -Force -ErrorAction SilentlyContinue).Count
}

foreach ($pair in @(
    @{ Label = 'temp/  '; Path = $TempDir },
    @{ Label = '_build/'; Path = $BuildDir }
)) {
    $count = Get-TreeFileCount -Root $pair.Path
    if ($count -lt 0) {
        Info ($pair.Label + ' : not present')
    } else {
        Info ($pair.Label + ' : ' + $count + ' file(s)')
    }
}

# A leftover mix_lock* directory makes the next compile fail with
# "permission denied" (documented in TEST_REPORT.md 6.14), so its presence is
# worth flagging here rather than debugging it later.
$lockRoots = @($env:TEMP, $env:TMP) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique
$staleLocks = @()
foreach ($lockRoot in $lockRoots) {
    if (-not (Test-Path -Path $lockRoot)) { continue }
    foreach ($lock in @(Get-ChildItem -Path $lockRoot -Directory -Filter 'mix_lock*' -Force -ErrorAction SilentlyContinue)) {
        $staleLocks += $lock.FullName
    }
}
if ($staleLocks.Count -eq 0) {
    Ok 'no stale mix_lock directory in TEMP'
} else {
    Warn ($staleLocks.Count.ToString() + ' stale mix_lock director(ies) in TEMP')
    foreach ($lock in $staleLocks) { Info ('  ' + $lock) }
    Info 'build.ps1 and test.ps1 clear these automatically; a manual run needs'
    Info 'Remove-Item -Recurse -Force on the path above.'
}

# ============================================================================
# 12. Summary
# ============================================================================

Section '12. Summary'

Emit ''
Emit ('  Checks passed   : ' + $script:CountOk)
Emit ('  Warnings        : ' + $script:CountWarn)
Emit ('  Failures        : ' + $script:CountFail)
Emit ('  Skipped         : ' + $script:CountSkip)
Emit ''

if ($script:CountFail -gt 0) {
    Emit '  Result: required components are missing.' -Color Red
    Emit '          Review the [FAIL] lines above.' -Color Red
} elseif ($script:CountWarn -gt 0) {
    Emit '  Result: environment is usable, with warnings.' -Color Yellow
    Emit '          Review the [WARN] lines above.' -Color Yellow
} else {
    Emit '  Result: environment is ready.' -Color Green
}

Emit ''
Emit '  This script always exits with code 0: it reports, it does not gate.'
Emit '  For a pass/fail gate use build.ps1 or test.ps1.'

# ============================================================================
# Write the report file
# ============================================================================

if (-not $NoSave) {
    try {
        # Resolved against this script, not the caller's working directory:
        # the binding is meant to be copied out and run from anywhere.
        $absolutePath = $ReportPath
        if (-not [System.IO.Path]::IsPathRooted($absolutePath)) {
            $absolutePath = Join-Path $ScriptDir $absolutePath
        }

        $parentDir = Split-Path -Parent $absolutePath
        if (-not [string]::IsNullOrEmpty($parentDir) -and -not (Test-Path -Path $parentDir -PathType Container)) {
            [void](New-Item -ItemType Directory -Path $parentDir -Force)
        }

        $text = ($script:ReportLines -join [Environment]::NewLine)
        $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($absolutePath, $text, $utf8NoBom)

        if (-not $Quiet) {
            Write-Host ''
            Write-Host ('Report saved to: ' + $absolutePath) -ForegroundColor Green
        }
    } catch {
        if (-not $Quiet) {
            Write-Host ''
            Write-Host ('Could not write report file: ' + $_.Exception.Message) -ForegroundColor Red
            Write-Host 'Use -NoSave to skip the file, or -ReportPath to pick another location.' -ForegroundColor Red
        }
    }
}

exit 0
