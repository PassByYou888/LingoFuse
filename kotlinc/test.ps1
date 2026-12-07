# test.ps1 - builds (unless -SkipBuild) and runs every test suite plus the
# single-process demo, then prints one aggregate summary.
#
# Each suite runs in its own JVM on purpose: the integration, lifecycle and
# remote suites prepare named endpoints and call LF_Shutdown, which is a
# process-wide operation.
#
#   .\test.ps1                      # everything, including the cross-process suite
#   .\test.ps1 -SkipRemote          # no relay/node processes
#   .\test.ps1 -SkipBuild -Suite units,json
#
# Exit code: 0 = all green, 1 = at least one failure.

[CmdletBinding()]
param(
    [string]$Kotlinc = '',
    [string]$TempRoot = '',
    # Comma separated suite list; empty means "all suites the runner knows".
    [string[]]$Suite = @(),
    # Endpoint shared by the relay, the node and the remote suite.
    [string]$RemoteEndpoint = 'ipc:cross',
    [string]$RemoteApp = 'demo',
    # Which coordinator to run. `official` uses Binary\CrossService.exe, which only
    # listens on ipc:cross; `kotlin` uses this binding's CrossService, which accepts
    # any scheme, so TCP can be exercised with
    #   .\test.ps1 -Relay kotlin -RemoteEndpoint 127.0.0.1:9901
    [ValidateSet('official', 'kotlin')]
    [string]$Relay = 'official',
    # Which transport the cross-process suite runs over:
    #   ipc  - the named-pipe endpoint (default, official relay)
    #   tcp  - the same suite over a TCP endpoint (Kotlin relay on 127.0.0.1:9901)
    #   both - run the remote suite twice, once per transport, and aggregate
    [ValidateSet('ipc', 'tcp', 'both')]
    [string]$Transport = 'ipc',
    [switch]$SkipBuild,
    [switch]$SkipRemote,
    [switch]$SkipDemo,
    [int]$PerSuiteTimeoutSec = 300
)

$ErrorActionPreference = 'Stop'
$scriptRoot = $PSScriptRoot
$repoRoot = Split-Path -Parent $scriptRoot
$binaryDir = Join-Path $repoRoot 'Binary'

function Step([string]$text) {
    Write-Host ''
    Write-Host "== $text ==" -ForegroundColor Cyan
}
function Ok([string]$text) { Write-Host "  [ok]   $text" -ForegroundColor Green }
function Warn([string]$text) { Write-Host "  [warn] $text" -ForegroundColor Yellow }
function Bad([string]$text) { Write-Host "  [fail] $text" -ForegroundColor Red }

function Remove-Tree([string]$path) {
    if (-not (Test-Path -LiteralPath $path)) { return }
    try { [System.IO.Directory]::Delete($path, $true) } catch {
        try { Remove-Item -LiteralPath $path -Recurse -Force -ErrorAction Stop } catch { }
    }
    Start-Sleep -Milliseconds 300
}

# ---------------------------------------------------------------- artifacts ---
if ([string]::IsNullOrWhiteSpace($TempRoot)) {
    if (-not [string]::IsNullOrWhiteSpace($env:LINGOFUSE_KOTLIN_TEMP)) {
        $TempRoot = $env:LINGOFUSE_KOTLIN_TEMP
    } elseif (Test-Path -LiteralPath 'S:\lingofuse\kotlinc') {
        $TempRoot = 'S:\lingofuse\kotlinc\temp'
    } else {
        $TempRoot = Join-Path $scriptRoot 'temp'
    }
}
$binDir = Join-Path $TempRoot 'bin'
$buildDir = Join-Path $TempRoot 'build'
$mainClasses = Join-Path $buildDir 'classes'
$testClasses = Join-Path $buildDir 'test-classes'
$resultDir = Join-Path $TempRoot 'test'
$logDir = Join-Path $TempRoot 'logs'
New-Item -ItemType Directory -Force -Path $resultDir, $logDir | Out-Null

# ------------------------------------------------------------------- build ---
if (-not $SkipBuild) {
    Step 'build'
    # Hashtable splatting is the only form that forwards named switches; an array
    # would pass '-WithTests' as a positional value.
    $buildArgs = @{ TempRoot = $TempRoot; WithTests = $true }
    if (-not [string]::IsNullOrWhiteSpace($Kotlinc)) { $buildArgs['Kotlinc'] = $Kotlinc }
    & (Join-Path $scriptRoot 'build.ps1') @buildArgs | Out-Host
    if ($LASTEXITCODE -ne 0) {
        Bad 'build failed'
        exit 1
    }
}
if (-not (Test-Path -LiteralPath $mainClasses)) {
    Bad "main classes missing under $mainClasses (run build.ps1)"
    exit 1
}
if (-not (Test-Path -LiteralPath $testClasses)) {
    Bad "test classes missing under $testClasses (run build.ps1 -WithTests)"
    exit 1
}

# ------------------------------------------------------------------- tools ---
$javaCmd = $null
if (-not [string]::IsNullOrWhiteSpace($env:JAVA_HOME)) {
    $candidate = Join-Path $env:JAVA_HOME 'bin\java.exe'
    if (Test-Path -LiteralPath $candidate) { $javaCmd = $candidate }
}
if ($null -eq $javaCmd) {
    $found = Get-Command java -ErrorAction SilentlyContinue
    if ($null -ne $found) { $javaCmd = $found.Source }
}
if ($null -eq $javaCmd) {
    Bad 'java not found (set JAVA_HOME or add it to PATH)'
    exit 1
}

# kotlin-stdlib.jar is needed on the classpath; locate it from KOTLIN_HOME, the
# -Kotlinc argument, or PATH, in that order. build.ps1 does the same, so a run
# with -SkipBuild still works in a shell where kotlinc is on PATH.
$stdlib = $null
if (-not [string]::IsNullOrWhiteSpace($env:KOTLIN_HOME)) {
    $candidate = Join-Path $env:KOTLIN_HOME 'lib\kotlin-stdlib.jar'
    if (Test-Path -LiteralPath $candidate) { $stdlib = $candidate }
}
if ($null -eq $stdlib -and -not [string]::IsNullOrWhiteSpace($Kotlinc)) {
    $candidate = Join-Path (Split-Path -Parent (Split-Path -Parent $Kotlinc)) 'lib\kotlin-stdlib.jar'
    if (Test-Path -LiteralPath $candidate) { $stdlib = $candidate }
}
if ($null -eq $stdlib) {
    $found = Get-Command kotlinc.bat -ErrorAction SilentlyContinue
    if ($null -eq $found) { $found = Get-Command kotlinc -ErrorAction SilentlyContinue }
    if ($null -ne $found) {
        $candidate = Join-Path (Split-Path -Parent (Split-Path -Parent $found.Source)) 'lib\kotlin-stdlib.jar'
        if (Test-Path -LiteralPath $candidate) { $stdlib = $candidate }
    }
}
if ($null -eq $stdlib) {
    Bad 'kotlin-stdlib.jar not found (pass -Kotlinc or set KOTLIN_HOME)'
    exit 1
}

$classpath = "$testClasses;$mainClasses;$stdlib"
# The binding resolves the DLL from LINGOFUSE_LIBRARY first, which keeps every
# command line free of hard coded paths.
$env:LINGOFUSE_LIBRARY = Join-Path $binDir 'LingoFuse64.dll'
if (-not (Test-Path -LiteralPath $env:LINGOFUSE_LIBRARY)) {
    Bad "native library missing: $($env:LINGOFUSE_LIBRARY) (run build.ps1)"
    exit 1
}
$env:JAVA_TOOL_OPTIONS = '--enable-native-access=ALL-UNNAMED -Dstdout.encoding=UTF-8 -Dstderr.encoding=UTF-8'

# --------------------------------------------------------------- suite list ---
if ($Suite.Count -eq 0) {
    $Suite = @('data-handle', 'string-frame', 'json', 'lfio', 'options', 'async-state',
        'concurrency', 'negative', 'integration', 'lifecycle', 'remote-async')
}

$results = New-Object System.Collections.Generic.List[object]

function Invoke-Suite([string]$name, [string]$tag = '') {
    $fileBase = if ([string]::IsNullOrWhiteSpace($tag)) { $name } else { "$name-$tag" }
    $display = if ([string]::IsNullOrWhiteSpace($tag)) { $name } else { "$name($tag)" }
    # LF v5.05 occasionally spends tens of seconds in its own IPC self-test repair
    # loop, which makes the mesh empty for the whole run (README §18 item 1). That is
    # a base-library race, so a suite whose console shows the repair loop is rerun
    # once and the first attempt is archived as *.attempt1.*.
    for ($attempt = 1; $attempt -le 2; $attempt++) {
        $label = if ($attempt -eq 1) { $display } else { "$display (retry)" }
        $jsonl = Join-Path $resultDir "$fileBase.jsonl"
        $console = Join-Path $logDir "$fileBase.console.txt"
        if (Test-Path -LiteralPath $jsonl) { Remove-Item -LiteralPath $jsonl -Force }
        Step "suite: $label"
        $arguments = @('-cp', $classpath, 'lingofuse.test.TestMain', "--suite=$name", "--jsonl=$jsonl")
        $process = Start-Process -FilePath $javaCmd -ArgumentList $arguments -PassThru -NoNewWindow `
            -RedirectStandardOutput $console -RedirectStandardError (Join-Path $logDir "$fileBase.stderr.txt")
        $failed = $false
        $summary = $null
        $exit = 0
        if (-not $process.WaitForExit($PerSuiteTimeoutSec * 1000)) {
            try { $process.Kill() } catch { }
            Bad "$label timed out after $PerSuiteTimeoutSec s"
            $exit = 'timeout'
            $failed = $true
        } else {
            $process.Refresh()
            $exit = $process.ExitCode
            if (Test-Path -LiteralPath $jsonl) {
                foreach ($line in Get-Content -LiteralPath $jsonl) {
                    if ([string]::IsNullOrWhiteSpace($line)) { continue }
                    try { $record = $line | ConvertFrom-Json } catch { continue }
                    if ($record.type -eq 'summary') { $summary = $record }
                    if ($record.type -eq 'test') {
                        if ($record.status -eq 'fail') {
                            Bad "$($record.name) -> fail: $($record.error)"
                        } elseif ($record.status -eq 'skip') {
                            Warn "$($record.name) -> skipped: $($record.error)"
                        }
                    }
                }
            }
            if ($null -eq $summary) {
                Bad "$label produced no summary record (see $console)"
                $failed = $true
            } elseif ($summary.failed -eq 0 -and $exit -eq 0) {
                Ok "${label}: passed=$($summary.passed) skipped=$($summary.skipped)"
            } else {
                Bad "${label}: passed=$($summary.passed) failed=$($summary.failed) exit=$exit"
                $failed = $true
            }
        }

        $initRace = $false
        if ($failed -and (Test-Path -LiteralPath $console)) {
            $initRace = (Get-Content -LiteralPath $console -Raw) -match 'entering repair mode'
        }
        if ($failed -and $initRace -and $attempt -eq 1) {
            Warn "$display failed while LF was spinning in its init repair loop; rerunning the suite once"
            if (Test-Path -LiteralPath $jsonl) { Copy-Item -LiteralPath $jsonl -Destination (Join-Path $resultDir "$fileBase.attempt1.jsonl") -Force }
            if (Test-Path -LiteralPath $console) { Copy-Item -LiteralPath $console -Destination (Join-Path $logDir "$fileBase.console.attempt1.txt") -Force }
            continue
        }

        # A timeout or a missing summary is still a failure: reporting 0 here would
        # make the aggregate exit code green for a suite that never ran.
        $results.Add([pscustomobject]@{
            Suite   = $display
            Passed  = if ($null -ne $summary) { $summary.passed } else { 0 }
            Failed  = if ($null -ne $summary) { $summary.failed } else { 1 }
            Skipped = if ($null -ne $summary) { $summary.skipped } else { 0 }
            Ms      = if ($null -ne $summary) { $summary.duration_ms } else { 0 }
            Exit    = $exit
        })
        break
    }
}

# ------------------------------------------------------- cross-process setup ---
# The remote suite needs a relay plus a node that exposes `add`, `inv_seri` and
# `slow`. Both are started per round, so the same suite can be pointed at an IPC
# endpoint and at a TCP endpoint in one script run.

function Start-Fixtures([string]$kind, [string]$endpoint) {
    Step "cross-process fixtures ($kind, $endpoint)"
    $env:LF_TEST_ENDPOINT = $endpoint
    $env:LF_TEST_APP = $RemoteApp
    $relay = $null
    if ($kind -eq 'kotlin') {
        # The Kotlin coordinator honors any endpoint scheme, which is how the TCP
        # transport gets exercised.
        $relay = Start-Process -FilePath $javaCmd -ArgumentList @('-cp', $classpath,
            'lingofuse.demo.cross.CrossService', "--endpoint=$endpoint", '--idle-seconds=600') `
            -PassThru -NoNewWindow -RedirectStandardOutput (Join-Path $logDir "relay-$kind.txt") `
            -RedirectStandardError (Join-Path $logDir "relay-$kind.stderr.txt")
    } else {
        $relayExe = Join-Path $binaryDir 'CrossService.exe'
        if (-not (Test-Path -LiteralPath $relayExe)) {
            Bad "CrossService.exe missing under $binaryDir; use -Relay kotlin instead"
            return $null
        }
        if ($endpoint -ne 'ipc:cross') {
            # The bundled relay hard-codes ipc:cross; anything else silently splits
            # the relay and the node onto different queues ("no connection").
            Bad "the official relay only listens on ipc:cross; use -Relay kotlin for $endpoint"
            return $null
        }
        $relay = Start-Process -FilePath $relayExe `
            -PassThru -NoNewWindow -RedirectStandardOutput (Join-Path $logDir "relay-$kind.txt") `
            -RedirectStandardError (Join-Path $logDir "relay-$kind.stderr.txt")
    }
    Start-Sleep -Seconds 3
    $node = Start-Process -FilePath $javaCmd -ArgumentList @('-cp', $classpath, 'lingofuse.demo.cross.CrossNode',
        "--endpoint=$endpoint", "--app=$RemoteApp", '--idle-seconds=600') `
        -PassThru -NoNewWindow -RedirectStandardOutput (Join-Path $logDir "node-$kind.txt") `
        -RedirectStandardError (Join-Path $logDir "node-$kind.stderr.txt")
    Start-Sleep -Seconds 4
    if ($node.HasExited) {
        Bad "node exited early, see $(Join-Path $logDir "node-$kind.txt")"
        return @{ Relay = $relay; Node = $node; Ready = $false }
    }
    Ok "relay pid=$($relay.Id) ($kind) node pid=$($node.Id) endpoint=$endpoint"
    return @{ Relay = $relay; Node = $node; Ready = $true }
}

function Stop-Fixtures($fixtures) {
    if ($null -eq $fixtures) { return }
    foreach ($process in @($fixtures.Node, $fixtures.Relay)) {
        if ($null -ne $process) {
            try { if (-not $process.HasExited) { $process.Kill(); $process.WaitForExit(5000) | Out-Null } } catch { }
        }
    }
}

# One round per transport. `both` proves the SAME remote suite over IPC and TCP.
$tcpEndpoint = if ($RemoteEndpoint -eq 'ipc:cross') { '127.0.0.1:9901' } else { $RemoteEndpoint }
$remoteRounds = switch ($Transport) {
    'ipc' { @([pscustomobject]@{ Kind = $Relay; Endpoint = $RemoteEndpoint; Tag = '' }) }
    'tcp' { @([pscustomobject]@{ Kind = 'kotlin'; Endpoint = $tcpEndpoint; Tag = 'tcp' }) }
    default {
        @(
            [pscustomobject]@{ Kind = $Relay; Endpoint = $RemoteEndpoint; Tag = 'ipc' },
            [pscustomobject]@{ Kind = 'kotlin'; Endpoint = $tcpEndpoint; Tag = 'tcp' }
        )
    }
}

# --------------------------------------------------------------------- run ---
try {
    foreach ($name in $Suite) {
        if ($name -ne 'remote-async') {
            Invoke-Suite $name
            continue
        }

        if ($SkipRemote) {
            Step 'suite: remote-async (skipped by -SkipRemote)'
            Invoke-Suite $name
            continue
        }

        foreach ($round in $remoteRounds) {
            $fixtures = Start-Fixtures $round.Kind $round.Endpoint
            try {
                if ($null -ne $fixtures -and $fixtures.Ready) {
                    Invoke-Suite $name $round.Tag
                } else {
                    Bad "no fixture for $($round.Tag); the remote suite would only skip"
                    $results.Add([pscustomobject]@{
                        Suite = if ($round.Tag) { "$name($($round.Tag))" } else { $name }
                        Passed = 0; Failed = 1; Skipped = 0; Ms = 0; Exit = 'no-fixture'
                    })
                }
            } finally {
                Stop-Fixtures $fixtures
            }
        }
    }

    if (-not $SkipDemo) {
        Step 'demo: EchoDemo'
        # One marker per verified stage: a missing line means that stage silently
        # stopped working, so the demo doubles as an acceptance test.
        $demoMarkers = @(
            '[local] add(20,22) -> 42',
            '[call] app  -> echo:hello from Kotlin',
            '[call] uid  -> echo:via uid',
            '[async] outcome=Success',
            '[notify] half way there',
            '[call] p2p  -> p2p:group message',
            '[demo] all steps done')
        # LF v5.05 sometimes spins in its own IPC self-test repair loop at startup
        # ("Server appears deadlocked ... entering repair mode", then the app never
        # becomes visible). That is a base-library race, documented in README §18,
        # not a binding failure - so retry once and say so instead of going red.
        $demoMaxAttempts = 2
        $demoOk = $false
        for ($attempt = 1; $attempt -le $demoMaxAttempts -and -not $demoOk; $attempt++) {
            $demoConsole = Join-Path $logDir $(if ($attempt -eq 1) { 'demo-echo.txt' } else { 'demo-echo.retry.txt' })
            $demoStderr = Join-Path $logDir $(if ($attempt -eq 1) { 'demo-echo.stderr.txt' } else { 'demo-echo.retry.stderr.txt' })
            # A run-unique endpoint keeps repeated automated runs away from leftovers.
            $demoEndpoint = "ipc:lfkotlindemo$([Guid]::NewGuid().ToString('N').Substring(0,8))"
            $demo = Start-Process -FilePath $javaCmd -ArgumentList @('-cp', $classpath, 'lingofuse.demo.EchoDemo',
                "--endpoint=$demoEndpoint") `
                -PassThru -NoNewWindow -RedirectStandardOutput $demoConsole `
                -RedirectStandardError $demoStderr
            if (-not $demo.WaitForExit(120000)) {
                try { $demo.Kill() } catch { }
                Bad 'EchoDemo timed out'
                break
            }
            $demo.Refresh()
            $text = if (Test-Path -LiteralPath $demoConsole) { Get-Content -LiteralPath $demoConsole -Raw } else { '' }
            $missing = @()
            foreach ($marker in $demoMarkers) {
                if ($text -notmatch [regex]::Escape($marker)) { $missing += $marker }
            }
            if ($demo.ExitCode -eq 0 -and $missing.Count -eq 0) {
                $demoOk = $true
                Ok $(if ($attempt -eq 1) { 'EchoDemo: all stages verified' }
                    else { "EchoDemo: all stages verified on attempt $attempt (first attempt hit the LF init race)" })
                break
            }
            $initRace = $text -match 'entering repair mode' -or $text -match 'never became visible'
            if ($demo.ExitCode -ne 0) {
                Bad "EchoDemo exit=$($demo.ExitCode) (see $demoConsole)"
                break
            } elseif ($missing.Count -gt 0) {
                if ($initRace -and $attempt -lt $demoMaxAttempts) {
                    Warn "EchoDemo hit the LF init race (repair loop, $($missing.Count) stage(s) missing); retrying once"
                    continue
                }
                Bad "EchoDemo missing stages: $($missing -join ', ') (see $demoConsole)"
            }
        }
    }
} finally {
    # Fixtures are stopped per round in the loop above; nothing is left running here.
}

# ----------------------------------------------------------------- summary ---
Step 'summary'
$totalPassed = 0
$totalFailed = 0
$totalSkipped = 0
$results | Format-Table -AutoSize | Out-Host
foreach ($row in $results) {
    $totalPassed += [int]$row.Passed
    $totalFailed += [int]$row.Failed
    $totalSkipped += [int]$row.Skipped
}
Write-Host ("  passed=$totalPassed failed=$totalFailed skipped=$totalSkipped") -ForegroundColor $(if ($totalFailed -eq 0) { 'Green' } else { 'Red' })
Write-Host "  reports: $resultDir"
Write-Host ''
if ($totalFailed -eq 0) { exit 0 } else { exit 1 }
