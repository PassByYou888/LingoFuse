#Requires -Version 5.1
<#
.SYNOPSIS
    Run the LingoFuse Elixir binding test suites.

.DESCRIPTION
    Wraps "mix test" with the checks this binding needs:

      * a stale Mix lock directory from a previous crashed run is cleared
        first (ExUnit then fails with "permission denied" during compile);
      * the NIF is built when nif/lingofuse_nif.dll is missing, so a fresh
        checkout can be tested with one command;
      * the exit code is interpreted: 0xC0000005 means the native mesh was
        still alive when the VM halted, not a plain test failure, and the
        script says so instead of printing a bare exit code.

    Suites (52 cases, about 70 seconds on the reference host):

      test/native_test.exs            NIF loading and symbol resolution
      test/data_handle_test.exs       payload buffer
      test/app_handle_test.exs        application handles and API registration
      test/local_dispatch_test.exs    in process dispatch
      test/diagnostics_test.exs       status stream, log bridge, options
      test/lifecycle_test.exs         prepare -> teardown -> rebuild
      test/interop_elixir_test.exs    Elixir <-> Elixir (uid routing, FIFO)
      test/interop_python_test.exs    Elixir -> Python
      test/interop_pascal_test.exs    Elixir -> Pascal
      test/service_interop_test.exs   Python / Pascal -> Elixir

.PARAMETER File
    Run a single test file, for example "test/diagnostics_test.exs".

.PARAMETER Trace
    Pass --trace: one line per test instead of progress dots.

.PARAMETER Seed
    Pass --seed <N> for a reproducible ExUnit run order.

.PARAMETER SkipBuild
    Never build the NIF; fail fast if the artefact is missing.

.PARAMETER RequireNative
    Fail fast when the NIF is missing instead of building it. Useful in CI
    where a silent rebuild would hide a broken artefact.

.PARAMETER Log
    Also write the full output to temp/logs/test-<timestamp>.log. clean.ps1
    removes it.

.EXAMPLE
    .\test.ps1
    Build if needed, then run all 52 cases.

.EXAMPLE
    .\test.ps1 -File test/interop_python_test.exs -Trace
    One suite, verbose.

.EXAMPLE
    .\test.ps1 -RequireNative
    CI mode: never build, fail if the NIF is absent.

.EXAMPLE
    .\test.ps1 -Log
    Full run, keeping the output for later inspection.
#>

[CmdletBinding()]
param(
    [string]$File,
    [switch]$Trace,
    [int]$Seed = 0,
    [switch]$SkipBuild,
    [switch]$RequireNative,
    [switch]$Log
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$global:LASTEXITCODE = 0

# --- Paths -----------------------------------------------------------------

$ScriptDir = $PSScriptRoot

if (-not (Test-Path -Path (Join-Path $ScriptDir 'mix.exs') -PathType Leaf)) {
    Write-Host '[FATAL] mix.exs not found; test.ps1 must sit in the binding root' -ForegroundColor Red
    exit 1
}

$NifSource = Join-Path (Join-Path $ScriptDir 'nif') 'lingofuse_nif.dll'
$AltSource = Join-Path (Join-Path $ScriptDir 'nif') 'lingofuse_nif.so'
$LogDir = Join-Path (Join-Path $ScriptDir 'temp') 'logs'

# Volumes where Windows faults on teardown surface as these exit codes.
$AvExitCode = 3221225477
$AvExitCodeSigned = -1073741819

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

function Get-NativeArtifact {
    foreach ($candidate in @($NifSource, $AltSource)) {
        if (Test-Path -Path $candidate -PathType Leaf) {
            return $candidate
        }
    }
    return $null
}

function Clear-StaleMixLocks {
    # Mix keeps a lock directory under %TEMP% while it compiles. A crash leaves
    # it behind and the next compile fails with "permission denied".
    $roots = @($env:TEMP, $env:TMP) | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique
    $removed = 0
    foreach ($root in $roots) {
        if (-not (Test-Path -Path $root)) {
            continue
        }
        $locks = Get-ChildItem -Path $root -Directory -Filter 'mix_lock*' -Force -ErrorAction SilentlyContinue
        foreach ($lock in $locks) {
            try {
                Remove-Item -LiteralPath $lock.FullName -Recurse -Force -ErrorAction Stop
                $removed++
                Write-Host "    cleared: $($lock.Name)" -ForegroundColor Yellow
            } catch {
                Write-Host "    could not clear: $($lock.Name) ($($_.Exception.Message))" -ForegroundColor Red
            }
        }
    }
    if ($removed -eq 0) {
        Write-Host '    none found' -ForegroundColor DarkGray
    }
}

Write-Banner 'LingoFuse Elixir binding - test'

# --- Step 1: preflight -----------------------------------------------------

Write-Step 'preflight'

$Mix = Resolve-Tool 'mix'
if ($null -eq $Mix) {
    Write-Host '[FATAL] mix not found on PATH' -ForegroundColor Red
    Write-Host '        Add the Elixir bin directory to PATH, then retry.' -ForegroundColor Yellow
    exit 1
}
Write-Host "    mix     : $Mix" -ForegroundColor Gray

$testPath = $null
if (-not [string]::IsNullOrWhiteSpace($File)) {
    if ([System.IO.Path]::IsPathRooted($File)) {
        $testPath = $File
    } else {
        $testPath = Join-Path $ScriptDir $File
    }
    if (-not (Test-Path -Path $testPath -PathType Leaf)) {
        Write-Host "[FATAL] test file not found: $File" -ForegroundColor Red
        exit 1
    }
    Write-Host "    suite   : $File" -ForegroundColor Gray
} else {
    Write-Host '    suite   : all' -ForegroundColor Gray
}

# --- Step 2: clear stale locks ---------------------------------------------

Write-Step 'mix lock'
Clear-StaleMixLocks

# --- Step 3: native artefact ----------------------------------------------

Write-Step 'native artefact'

$artifact = Get-NativeArtifact
if ($null -eq $artifact) {
    if ($SkipBuild -or $RequireNative) {
        $reason = if ($RequireNative) { '-RequireNative' } else { '-SkipBuild' }
        Write-Host "[FATAL] nif/lingofuse_nif.dll is missing ($reason forbids building it)" -ForegroundColor Red
        Write-Host '        Run .\build.ps1 first.' -ForegroundColor Yellow
        exit 1
    }
    Write-Host '    missing, building it now (mix lingofuse.build_nif)' -ForegroundColor Yellow
    Push-Location $ScriptDir
    try {
        & $Mix 'lingofuse.build_nif'
        $code = $LASTEXITCODE
    } finally {
        Pop-Location
    }
    if ($code -ne 0) {
        Write-Host "[FAIL] NIF build failed (exit code $code)" -ForegroundColor Red
        exit $code
    }
    $artifact = Get-NativeArtifact
    if ($null -eq $artifact) {
        Write-Host '[FAIL] the build reported success but produced no artefact' -ForegroundColor Red
        exit 1
    }
}

$info = Get-Item -LiteralPath $artifact
Write-Host ("    {0}  {1} bytes  {2:yyyy-MM-dd HH:mm:ss}" -f $info.Name, $info.Length, $info.LastWriteTime) -ForegroundColor Gray

# --- Step 4: mix test ------------------------------------------------------

$testArgs = @('test')
if ($null -ne $testPath) {
    $testArgs += $testPath
}
if ($Trace) {
    $testArgs += '--trace'
}
if ($Seed -gt 0) {
    $testArgs += @('--seed', "$Seed")
}

Write-Step ("mix " + ($testArgs -join ' '))

$logFile = $null
if ($Log) {
    if (-not (Test-Path -Path $LogDir)) {
        New-Item -ItemType Directory -Path $LogDir -Force | Out-Null
    }
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $logFile = Join-Path $LogDir ("test-{0}.log" -f $stamp)
    Write-Host "    log     : $logFile" -ForegroundColor Gray
}

Write-Host ''

$startTime = Get-Date
$lines = @()

Push-Location $ScriptDir
try {
    # Tee-Object cannot combine -Variable and -FilePath, so the run streams to
    # the console through -Variable and the log file is written afterwards.
    & $Mix @testArgs 2>&1 | Tee-Object -Variable lines | Out-Host
    $code = $LASTEXITCODE
} finally {
    Pop-Location
}

$elapsed = (Get-Date) - $startTime

if ($null -ne $logFile -and $null -ne $lines) {
    try {
        $lines | Out-File -FilePath $logFile -Encoding utf8
    } catch {
        Write-Host "    could not write log: $($_.Exception.Message)" -ForegroundColor Yellow
        $logFile = $null
    }
}

# --- Step 5: interpret -----------------------------------------------------

$resultLine = $null
$failureLine = $null
foreach ($line in $lines) {
    $text = [string]$line
    if ($null -eq $resultLine -and $text -match '^\s*Result:\s*(.+)$') {
        $resultLine = $Matches[1].Trim()
    }
    if ($null -eq $failureLine -and $text -match '^\s*(\d+)\s+failure') {
        $failureLine = $Matches[1]
    }
}

$failed = $false
$avCrash = $false

if ($code -eq $AvExitCode -or $code -eq $AvExitCodeSigned) {
    $avCrash = $true
    $failed = $true
} elseif ($code -ne 0) {
    $failed = $true
} elseif ($null -ne $resultLine -and $resultLine -match '\b(\d+)\s+passed\b') {
    # A clean exit code is trusted; the parsed count is reported below.
    $failed = $false
}

Write-Banner 'Summary'

if ($null -ne $resultLine) {
    Write-Host "  ExUnit  : $resultLine" -ForegroundColor White
}
Write-Host ("  elapsed : {0:N1} s" -f $elapsed.TotalSeconds) -ForegroundColor White
Write-Host ("  exit    : {0}" -f $code) -ForegroundColor White
if ($null -ne $logFile) {
    Write-Host "  log     : $logFile" -ForegroundColor White
}
Write-Host ''

if ($avCrash) {
    Write-Host '  RESULT: CRASHED (access violation during teardown)' -ForegroundColor Red
    Write-Host ("          exit code 0x{0:X8}" -f $AvExitCode) -ForegroundColor Red
    Write-Host '          The native mesh was still running when the VM halted.' -ForegroundColor Yellow
    Write-Host '          A suite that leaves it alive must call Framework.shutdown/0 in on_exit;' -ForegroundColor Yellow
    Write-Host '          see TEST_REPORT.md section 6.9 for the bisect that established this.' -ForegroundColor Yellow
    exit 1
}

if ($failed) {
    if ($null -ne $failureLine) {
        Write-Host ("  RESULT: FAILED ({0} failure(s))" -f $failureLine) -ForegroundColor Red
    } else {
        Write-Host '  RESULT: FAILED' -ForegroundColor Red
    }
    Write-Host '          Re-run with -Trace to see which case failed.' -ForegroundColor Yellow
    exit 1
}

Write-Host '  RESULT: PASSED' -ForegroundColor Green
Write-Host ''
Write-Host 'Tests passed.' -ForegroundColor Green
Write-Host ''

exit 0
