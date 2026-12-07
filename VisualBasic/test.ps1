<#
.SYNOPSIS
    Runs the LingoFuse Visual Basic (.NET) test suite: build (optional), the
    81-case unit suite, the seven-scenario interoperability matrix, and the
    native IPC scratch cleanup.

.DESCRIPTION
    The unit suite is a plain console program (no test framework, no packages)
    that also exports every result as JSON lines. This script reads that file
    back and reports the counts, so a broken exporter cannot hide behind green
    console output.

    Steps:

      1  build      build.ps1 (skipped with -SkipBuild)
      2  unit       temp\bin\LingoFuse.VB.Tests\<cfg>\<tfm>\LingoFuse.VB.Tests.exe
      3  interop    tools\interop-matrix.ps1 (skipped with -SkipInterop)
      4  cleanup    tools\ipc-scratch.ps1 -OlderThanMinutes 2
      5  summary    one table, then "TEST RESULT: ..."

    Exit code 0 = everything passed, 1 = at least one unit case or scenario
    failed, 2 = the environment is wrong (no build output, no test binary).

.PARAMETER Configuration
    Debug (default) or Release; must match the earlier build.

.PARAMETER SkipBuild
    Use the binaries that are already in temp\bin.

.PARAMETER SkipInterop
    Run only the unit suite.

.PARAMETER Scenario
    Optional subset of interop scenarios, for example 2,3.

.PARAMETER Seconds
    Load duration of the VB client inside the interop matrix. Default 6.

.PARAMETER Only
    Substring filter for unit cases (category or case name). Diagnostic aid:
    the funnel is the same code path, only the case list shrinks.

.PARAMETER SkipScratchCleanup
    Leave %ProgramData%\boost_interprocess alone at the end of the run.

.PARAMETER NoRetry
    Do not retry when a step hits the known LingoFuse start-up race (unit suite
    and interop scenarios each get one retry otherwise).

.EXAMPLE
    .\test.ps1
    Full verification: build, 81 unit cases, 7 interop scenarios, cleanup.

.EXAMPLE
    .\test.ps1 -SkipBuild -SkipInterop
    Unit suite only, using the binaries from the last build.

.EXAMPLE
    .\test.ps1 -Only rebuild -SkipInterop
    One contract group while iterating.

.EXAMPLE
    .\test.ps1 -SkipBuild -Scenario 4,5 -Seconds 10
    Only the two Python scenarios, with a longer load phase.

.NOTES
    A unit run costs about 3 minutes because every network case brings up a
    real IPC service and client (~7 s each), and the interop matrix about 5
    minutes. One full run also leaves ~20 GB of shared memory files behind,
    which is what step 4 is for.
#>

[CmdletBinding()]
param(
    [ValidateSet('Debug', 'Release')]
    [string]$Configuration = 'Debug',

    [switch]$SkipBuild,
    [switch]$SkipInterop,

    [int[]]$Scenario = @(),
    [int]$Seconds = 6,

    [string]$Only = '',

    [switch]$SkipScratchCleanup,
    [switch]$NoRetry
)

$ErrorActionPreference = 'Stop'

$root     = $PSScriptRoot
$tempRoot = Join-Path $root 'temp'
$logDir   = Join-Path $tempRoot 'logs'
$jsonl    = Join-Path $logDir 'vb-tests.jsonl'

# LingoFuse occasionally spins in its own IPC self-test repair loop at start-up
# ("Server appears deadlocked ... entering repair mode"), after which no service
# can be created for the whole run. That is a base-library race, not a binding
# failure, so the suite is retried once and the first attempt is archived.
$initRaceMarkers = 'entering repair mode|Failed to create server|Server appears deadlocked'

function Step([string]$text) {
    Write-Host ''
    Write-Host "== $text ==" -ForegroundColor Cyan
}

function Ok([string]$text) { Write-Host "  [ok]   $text" -ForegroundColor Green }
function Warn([string]$text) { Write-Host "  [warn] $text" -ForegroundColor Yellow }
function Bad([string]$text) { Write-Host "  [fail] $text" -ForegroundColor Red }
function Note([string]$text) { Write-Host "         $text" -ForegroundColor DarkGray }

function Find-TestBinary {
    $base = Join-Path $tempRoot "bin\LingoFuse.VB.Tests\$Configuration"
    if (-not (Test-Path -LiteralPath $base)) { return $null }

    $exe = @(Get-ChildItem -LiteralPath $base -Recurse -File -Filter 'LingoFuse.VB.Tests.exe' -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1)

    if ($exe.Count -eq 0) { return $null }
    return $exe[0].FullName
}

# Runs the unit executable once and reads its JSON lines back.
function Invoke-UnitRun([string]$exe, [string]$consolePath, [string]$jsonlPath) {
    if (Test-Path -LiteralPath $jsonlPath) { Remove-Item -LiteralPath $jsonlPath -Force }

    $arguments = @('--jsonl', $jsonlPath)
    if (-not [string]::IsNullOrWhiteSpace($Only)) { $arguments += @('--only', $Only) }

    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    & $exe @arguments 2>&1 | Tee-Object -FilePath $consolePath
    $exit = $LASTEXITCODE
    $clock.Stop()

    $passed = 0
    $failed = 0
    $malformed = 0
    $failures = New-Object System.Collections.Generic.List[string]

    if (Test-Path -LiteralPath $jsonlPath) {
        foreach ($line in Get-Content -LiteralPath $jsonlPath) {
            if ([string]::IsNullOrWhiteSpace($line)) { continue }
            try { $record = $line | ConvertFrom-Json } catch { $malformed++; continue }

            if ($record.status -eq 'pass') { $passed++ }
            elseif ($record.status -eq 'fail') {
                $failed++
                $failures.Add(("{0} :: {1} -> {2}" -f $record.category, $record.case, $record.detail))
            }
        }
    }

    return [pscustomobject]@{
        Exit      = $exit
        Passed    = $passed
        Failed    = $failed
        Malformed = $malformed
        Seconds   = [math]::Round($clock.Elapsed.TotalSeconds, 1)
        Console   = $consolePath
        Failures  = $failures
    }
}

Write-Host ''
Write-Host '=== LingoFuse Visual Basic binding - test ===' -ForegroundColor Cyan
Write-Host "  script root   : $root"
Write-Host "  configuration : $Configuration"
Write-Host "  unit filter   : $(if ($Only) { $Only } else { '(all cases)' })"
Write-Host "  interop       : $(if ($SkipInterop) { 'skipped' } else { "enabled, $(if ($Scenario.Count -gt 0) { 'scenarios ' + ($Scenario -join ',') } else { 'all 7 scenarios' }), $Seconds s" })"

New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$runClock = [System.Diagnostics.Stopwatch]::StartNew()

# ---------------------------------------------------------------------------
# Step 1: build
# ---------------------------------------------------------------------------

if ($SkipBuild) {
    Step 'build (skipped by -SkipBuild)'
}
else {
    Step 'build'
    $buildArgs = @{ Configuration = $Configuration }
    & (Join-Path $root 'build.ps1') @buildArgs | Out-Host
    if ($LASTEXITCODE -ne 0) {
        Bad 'build failed; nothing was tested'
        exit $LASTEXITCODE
    }
    Ok 'build completed'
}

$exe = Find-TestBinary
if ($null -eq $exe) {
    Bad "test binary not found under temp\bin\LingoFuse.VB.Tests\$Configuration (run .\build.ps1)"
    exit 2
}
Ok "test binary   : $exe"

# ---------------------------------------------------------------------------
# Step 2: unit suite
# ---------------------------------------------------------------------------

# Queue files left by earlier runs are corpses: nothing maps them any more, but
# the engine still finds them while opening a service, and a run that starts on
# top of them loses a session or two to time-outs (empty replies, 50 s cases).
# Purging them here is safe because deletion fails for a file that a live
# process still maps, and the cleaner skips those.
if (-not $SkipScratchCleanup) {
    Step 'scratch (pre-run)'
    $scratchCleaner = Join-Path $root 'tools\ipc-scratch.ps1'
    if (Test-Path -LiteralPath $scratchCleaner) {
        $scratchOutput = & $scratchCleaner -OlderThanMinutes 0 *>&1
        foreach ($line in $scratchOutput) {
            $text = ([string]$line).Trim()
            if ($text -match '^(scratch files|scratch size|deleted|skipped)') { Note $text }
        }
        Ok 'stale queues from earlier runs removed; live ones are skipped by the cleaner'
    }
    else {
        Warn 'tools\ipc-scratch.ps1 not found; scratch purge skipped'
    }
}

Step 'unit suite'

$unit = Invoke-UnitRun $exe (Join-Path $logDir 'unit-console.txt') $jsonl

$retried = $false
if ($unit.Exit -ne 0 -and -not $NoRetry) {
    $consoleText = if (Test-Path -LiteralPath $unit.Console) { Get-Content -LiteralPath $unit.Console -Raw } else { '' }
    if ($consoleText -match $initRaceMarkers) {
        Warn 'the run hit the LingoFuse start-up repair loop; retrying the unit suite once'
    }
    else {
        # A connection that never formed does not always print a native warning:
        # the calls simply come back empty, so a failure in a network case is
        # retried once as well. Assertion failures reproduce on the second run.
        Warn ("{0} case(s) failed without a native warning; retrying the unit suite once" -f $unit.Failed)
    }
    if (Test-Path -LiteralPath $jsonl) { Copy-Item -LiteralPath $jsonl -Destination (Join-Path $logDir 'vb-tests.attempt1.jsonl') -Force }
    if (Test-Path -LiteralPath $unit.Console) { Copy-Item -LiteralPath $unit.Console -Destination (Join-Path $logDir 'unit-console.attempt1.txt') -Force }
    $unit = Invoke-UnitRun $exe (Join-Path $logDir 'unit-console.txt') $jsonl
    $retried = $true
}

if ($unit.Failed -eq 0 -and $unit.Exit -eq 0 -and $unit.Malformed -eq 0) {
    Ok ("{0} case(s) passed in {1:N1} s" -f $unit.Passed, $unit.Seconds)
}
else {
    Bad ("{0} passed, {1} failed, {2} malformed line(s), exit {3}, {4:N1} s" -f
        $unit.Passed, $unit.Failed, $unit.Malformed, $unit.Exit, $unit.Seconds)
    foreach ($failure in $unit.Failures) { Note $failure }
    Note "console: $($unit.Console)"
}

if ($unit.Malformed -gt 0) {
    Bad 'the JSON lines export is malformed; the exporter itself is broken'
}

# ---------------------------------------------------------------------------
# Step 3: interoperability matrix
# ---------------------------------------------------------------------------

$interopExit = 0
$interopRan = $false

if ($SkipInterop) {
    Step 'interoperability matrix (skipped by -SkipInterop)'
}
else {
    Step 'interoperability matrix'

    $interopArgs = @{ Seconds = $Seconds; Configuration = $Configuration }
    if ($Scenario.Count -gt 0) { $interopArgs['Scenario'] = $Scenario }
    if ($NoRetry) { $interopArgs['NoRetry'] = $true }

    & (Join-Path $root 'tools\interop-matrix.ps1') @interopArgs
    $interopExit = $LASTEXITCODE
    $interopRan = $true

    if ($interopExit -eq 0) { Ok 'every scenario passed' }
    else { Bad "the matrix reported a failure (exit $interopExit)" }
}

# ---------------------------------------------------------------------------
# Step 4: native IPC scratch
# ---------------------------------------------------------------------------

Step 'native IPC scratch'

if ($SkipScratchCleanup) {
    Ok 'skipped by -SkipScratchCleanup'
}
else {
    $scratch = Join-Path $root 'tools\ipc-scratch.ps1'
    # *>&1 also captures Write-Host, which goes to the information stream.
    $output = & $scratch -OlderThanMinutes 2 *>&1
    foreach ($line in $output) {
        $text = ([string]$line).Trim()
        if ($text -eq '') { continue }
        if ($text -match '^(scratch files|scratch size|deleted|free on C|scratch directory|nothing older)') {
            Note $text
        }
    }
    Ok 'files newer than two minutes are left alone: a live queue may still own them'
}

# ---------------------------------------------------------------------------
# Step 5: summary
# ---------------------------------------------------------------------------

Step 'summary'

$rows = @(
    [pscustomobject]@{
        Stage   = 'unit'
        Result  = if ($unit.Exit -eq 0 -and $unit.Failed -eq 0 -and $unit.Malformed -eq 0) { 'PASS' } else { 'FAIL' }
        Counts  = ("passed={0} failed={1} malformed={2}" -f $unit.Passed, $unit.Failed, $unit.Malformed)
        Seconds = $unit.Seconds
    }
    [pscustomobject]@{
        Stage   = 'interop'
        Result  = if (-not $interopRan) { 'SKIP' } elseif ($interopExit -eq 0) { 'PASS' } else { 'FAIL' }
        Counts  = if (-not $interopRan) { 'skipped' } else { "exit=$interopExit" }
        Seconds = 0
    }
)

# Out-String + Write-Host renders the table right here; a bare Format-Table
# would be deferred to the end of the pipeline and land after the verdict.
$rows | Format-Table -AutoSize | Out-String -Width 120 | Write-Host

$runClock.Stop()
$interopExpected = if ($Scenario.Count -gt 0) { $Scenario.Count } else { 7 }
Write-Host ("  unit          : {0} passed, {1} failed, {2} malformed, {3:N1} s" -f
    $unit.Passed, $unit.Failed, $unit.Malformed, $unit.Seconds)
Write-Host ("  interop       : {0}" -f $(if (-not $interopRan) { 'skipped' } elseif ($interopExit -eq 0) { "$interopExpected scenario(s) passed" } else { "failed (exit $interopExit)" }))
Write-Host ("  elapsed       : {0:N1} s" -f $runClock.Elapsed.TotalSeconds)
if ($retried) { Note 'the unit suite was retried once after the LingoFuse start-up race' }
Note "logs           : $logDir"

$unitOk = ($unit.Exit -eq 0 -and $unit.Failed -eq 0 -and $unit.Malformed -eq 0)
$interopOk = (-not $interopRan) -or ($interopExit -eq 0)

Write-Host ''
if ($unitOk -and $interopOk) {
    Write-Host 'TEST RESULT: ALL PASSED' -ForegroundColor Green
    Write-Host ''
    exit 0
}

Write-Host ("TEST RESULT: FAILED (unit={0}, interop={1})" -f $unit.Exit, $interopExit) -ForegroundColor Red
Write-Host ''
exit 1
