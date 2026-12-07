#Requires -Version 5.1
<#
.SYNOPSIS
    Build the LingoFuse Elixir binding: Elixir sources and the C NIF.

.DESCRIPTION
    Steps performed, in order:

      1. preflight   mix / erl on PATH, and a C compiler (LINGOFUSE_CC,
                     clang, gcc or cl)
      2. mix lock    clear a stale lock directory left by a crashed run
      3. clean       optional, -Clean forwards to clean.ps1 (default level)
      4. compile     mix compile [--warnings-as-errors]
      5. nif         mix lingofuse.build_nif [--force]
      6. verify      nif/lingofuse_nif.dll exists, is non empty and report
                     its size and timestamp

    Everything is resolved relative to this script, so the directory can be
    copied or cloned anywhere. Intermediate objects and the compiler log stay
    in temp/build/; the only artefact written outside temp/ is the shared
    object under nif/.

    Environment variables honoured:
      LINGOFUSE_CC        C compiler to use instead of the auto detected one
      LINGOFUSE_SKIP_NIF  when set to 1/true/yes/on, skip the NIF step

.PARAMETER Force
    Rebuild the NIF even when it is newer than every source file.

.PARAMETER Clean
    Run clean.ps1 (default level) before building.

.PARAMETER SkipNif
    Skip the NIF step. Sets LINGOFUSE_SKIP_NIF=1 for this process.

.PARAMETER SkipCompile
    Skip "mix compile". Useful when only the C side changed.

.PARAMETER WarningsAsErrors
    Pass --warnings-as-errors to mix compile.

.EXAMPLE
    .\build.ps1
    Incremental build: compiles what changed, rebuilds the NIF only if stale.

.EXAMPLE
    .\build.ps1 -Clean -Force
    From scratch: wipe artefacts, then rebuild sources and NIF unconditionally.

.EXAMPLE
    .\build.ps1 -SkipNif
    Elixir only, for hosts without a C compiler.
#>

[CmdletBinding()]
param(
    [switch]$Force,
    [switch]$Clean,
    [switch]$SkipNif,
    [switch]$SkipCompile,
    [switch]$WarningsAsErrors
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$global:LASTEXITCODE = 0

# --- Paths -----------------------------------------------------------------

$ScriptDir = $PSScriptRoot
$NifSource = Join-Path (Join-Path $ScriptDir 'nif') 'lingofuse_nif.dll'
$AltSource = Join-Path (Join-Path $ScriptDir 'nif') 'lingofuse_nif.so'

if (-not (Test-Path -Path (Join-Path $ScriptDir 'mix.exs') -PathType Leaf)) {
    Write-Host '[FATAL] mix.exs not found; build.ps1 must sit in the binding root' -ForegroundColor Red
    exit 1
}

# --- Helpers ---------------------------------------------------------------

function Write-Banner {
    param([Parameter(Mandatory = $true)][string]$Text)
    Write-Host ''
    Write-Host '====================================================================' -ForegroundColor Magenta
    Write-Host "  $Text" -ForegroundColor Magenta
    Write-Host '====================================================================' -ForegroundColor Magenta
}

function Write-Step {
    param([Parameter(Mandatory = $true)][string]$Label)
    Write-Host ''
    Write-Host "==> $Label" -ForegroundColor Cyan
}

function Resolve-Tool {
    param([Parameter(Mandatory = $true)][string]$Name)
    $cmd = Get-Command $Name -ErrorAction SilentlyContinue
    if ($null -eq $cmd) {
        return $null
    }
    return $cmd.Source
}

function Resolve-Compiler {
    # Mirrors LingoFuse.NifBuilder.find_compiler/0 so that the preflight
    # reports exactly the compiler the build will use.
    $explicit = $env:LINGOFUSE_CC
    if (-not [string]::IsNullOrWhiteSpace($explicit)) {
        $resolved = Resolve-Tool $explicit
        if ($null -eq $resolved) {
            Write-Host "[FATAL] LINGOFUSE_CC='$explicit' does not resolve to an executable" -ForegroundColor Red
            return $null
        }
        return $resolved
    }
    foreach ($candidate in @('clang', 'gcc', 'cl')) {
        $resolved = Resolve-Tool $candidate
        if ($null -ne $resolved) {
            return $resolved
        }
    }
    return $null
}

Write-Banner 'LingoFuse Elixir binding - build'

# --- Step 1: preflight -----------------------------------------------------

Write-Step 'preflight'

$Mix = Resolve-Tool 'mix'
if ($null -eq $Mix) {
    Write-Host '[FATAL] mix not found on PATH' -ForegroundColor Red
    Write-Host '        Add the Elixir bin directory to PATH (it also provides elixir and iex).' -ForegroundColor Yellow
    exit 1
}
Write-Host "    mix     : $Mix" -ForegroundColor Gray

$Erl = Resolve-Tool 'erl'
if ($null -eq $Erl) {
    Write-Host '[FATAL] erl not found on PATH; install Erlang/OTP or fix PATH' -ForegroundColor Red
    exit 1
}
Write-Host "    erl     : $Erl" -ForegroundColor Gray

$Elixir = Resolve-Tool 'elixir'
if ($null -ne $Elixir) {
    try {
        $versionLine = & $Elixir --version 2>&1 | Select-Object -Last 1
        Write-Host "    version : $versionLine" -ForegroundColor Gray
    } catch {
        Write-Host '    version : (could not query elixir --version)' -ForegroundColor Yellow
    }
}

$NifEnabled = $true
if ($SkipNif) {
    $env:LINGOFUSE_SKIP_NIF = '1'
    Write-Host '    -SkipNif: LINGOFUSE_SKIP_NIF=1' -ForegroundColor Yellow
    $NifEnabled = $false
} elseif (-not [string]::IsNullOrWhiteSpace($env:LINGOFUSE_SKIP_NIF)) {
    Write-Host "    LINGOFUSE_SKIP_NIF already set: $env:LINGOFUSE_SKIP_NIF" -ForegroundColor Yellow
    if ($env:LINGOFUSE_SKIP_NIF -match '^(1|true|yes|on)$') {
        $NifEnabled = $false
    }
}

if ($NifEnabled) {
    $Compiler = Resolve-Compiler
    if ($null -eq $Compiler) {
        Write-Host '[FATAL] no C compiler found (tried LINGOFUSE_CC, clang, gcc, cl)' -ForegroundColor Red
        Write-Host '        Install clang or gcc, or set LINGOFUSE_CC, or pass -SkipNif.' -ForegroundColor Yellow
        exit 1
    }
    Write-Host "    cc      : $Compiler" -ForegroundColor Gray
} else {
    Write-Host '    cc      : (not required, NIF step disabled)' -ForegroundColor DarkGray
}

Write-Host '[ OK ] preflight' -ForegroundColor Green

# --- Step 2: stale Mix lock -------------------------------------------------

Write-Step 'mix lock'

# Mix keeps a lock directory under %TEMP% while it compiles and releases it at
# the end of the task. A crashed run leaves it behind, and the next compile
# fails either on acquisition or, worse, while releasing it ("Generated
# lingofuse app" followed by `lock_0: permission denied`). Clearing it up front
# is cheaper than diagnosing it a second time.
$lockRoots = @($env:TEMP, $env:TMP) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique
$locksCleared = 0
foreach ($lockRoot in $lockRoots) {
    if (-not (Test-Path -Path $lockRoot)) {
        continue
    }
    foreach ($lock in @(Get-ChildItem -Path $lockRoot -Directory -Filter 'mix_lock*' -Force -ErrorAction SilentlyContinue)) {
        try {
            Remove-Item -LiteralPath $lock.FullName -Recurse -Force -ErrorAction Stop
            $locksCleared++
            Write-Host "    cleared: $($lock.Name)" -ForegroundColor Yellow
        } catch {
            Write-Host "    could not clear: $($lock.Name) ($($_.Exception.Message))" -ForegroundColor Red
        }
    }
}
if ($locksCleared -eq 0) {
    Write-Host '    none found' -ForegroundColor DarkGray
}

# --- Step 3: optional clean ------------------------------------------------

if ($Clean) {
    Write-Step 'clean (clean.ps1)'
    $cleanScript = Join-Path $ScriptDir 'clean.ps1'
    if (-not (Test-Path -Path $cleanScript -PathType Leaf)) {
        Write-Host '[FATAL] -Clean given but clean.ps1 is missing' -ForegroundColor Red
        exit 1
    }
    Push-Location $ScriptDir
    try {
        & $cleanScript
        $code = $LASTEXITCODE
    } finally {
        Pop-Location
    }
    if ($code -ne 0) {
        Write-Host "[FAIL] clean.ps1 returned exit code $code" -ForegroundColor Red
        exit $code
    }
    Write-Host '[ OK ] clean' -ForegroundColor Green
}

# --- Step 4: mix compile ---------------------------------------------------

if ($SkipCompile) {
    Write-Step 'mix compile (skipped, -SkipCompile)'
} else {
    $compileArgs = @('compile')
    if ($WarningsAsErrors) {
        $compileArgs += '--warnings-as-errors'
    }
    Write-Step ("mix " + ($compileArgs -join ' '))
    Push-Location $ScriptDir
    try {
        & $Mix @compileArgs
        $code = $LASTEXITCODE
    } finally {
        Pop-Location
    }
    if ($code -ne 0) {
        Write-Host "[FAIL] mix compile (exit code $code)" -ForegroundColor Red
        exit $code
    }
    Write-Host '[ OK ] mix compile' -ForegroundColor Green
}

# --- Step 5: NIF -----------------------------------------------------------

if ($NifEnabled) {
    $nifArgs = @('lingofuse.build_nif')
    if ($Force) {
        $nifArgs += '--force'
    }
    Write-Step ("mix " + ($nifArgs -join ' '))
    Push-Location $ScriptDir
    try {
        & $Mix @nifArgs
        $code = $LASTEXITCODE
    } finally {
        Pop-Location
    }
    if ($code -ne 0) {
        Write-Host "[FAIL] NIF build (exit code $code)" -ForegroundColor Red
        Write-Host '        Object files and compiler output live in temp/build/.' -ForegroundColor Yellow
        exit $code
    }
    Write-Host '[ OK ] NIF build' -ForegroundColor Green
} else {
    Write-Step 'NIF build (skipped)'
}

# --- Step 6: verify --------------------------------------------------------

Write-Step 'verify artefact'

$artifact = $null
foreach ($candidate in @($NifSource, $AltSource)) {
    if (Test-Path -Path $candidate -PathType Leaf) {
        $artifact = $candidate
        break
    }
}

if ($null -eq $artifact) {
    if ($NifEnabled) {
        Write-Host '[FAIL] nif/lingofuse_nif.dll was not produced' -ForegroundColor Red
        exit 1
    }
    Write-Host '    skipped: NIF step disabled and no prebuilt artefact present' -ForegroundColor DarkGray
    Write-Host '[ OK ] verify (nothing to check)' -ForegroundColor Green
} else {
    $info = Get-Item -LiteralPath $artifact
    if ($info.Length -le 0) {
        Write-Host "[FAIL] $($info.Name) is empty" -ForegroundColor Red
        exit 1
    }
    Write-Host ("    {0}  {1} bytes  {2:yyyy-MM-dd HH:mm:ss}" -f $info.Name, $info.Length, $info.LastWriteTime) -ForegroundColor Gray
    Write-Host '[ OK ] verify artefact' -ForegroundColor Green
}

# --- Summary ---------------------------------------------------------------

Write-Banner 'Build completed'

Write-Host 'Next steps:' -ForegroundColor White
Write-Host '    .\test.ps1                 run the full suite (52 cases)' -ForegroundColor Gray
Write-Host '    .\test.ps1 -Trace          same, one line per test' -ForegroundColor Gray
Write-Host '    .\clean.ps1 -DryRun        preview what clean would remove' -ForegroundColor Gray
Write-Host ''

exit 0
