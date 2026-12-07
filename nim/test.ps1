# =============================================================================
# test.ps1 -- run the whole verification suite.
#
# Responsibility: TEST ONLY (it will build first if the binaries are missing).
#
# Layers, in order:
#   1. unit tests          pure in-process: wire format, handles, JSON, errors
#   2. e2e                 real IPC round trip against a live Nim node
#   3. interop matrix      Nim against C++ / Python / Pascal peers, both
#                          directions where the peer supports it
#
# Every artefact (binaries, logs, caches) stays under temp\. The script exits
# non-zero if ANY layer fails, and prints an explicit summary table.
#
# Usage:
#   .\test.ps1
#   .\test.ps1 -SkipBuild            # reuse existing binaries
#   .\test.ps1 -NoInterop            # Nim-only (no C++/Python/Pascal peers)
#   .\test.ps1 -PythonExe C:\py\python.exe
# =============================================================================
param(
    [switch]$SkipBuild,
    [switch]$NoInterop,
    [switch]$SkipUnit,
    [switch]$SkipE2E,
    [string]$Only = '',
    [string]$NimPath,
    [string]$BinaryDir,
    [string]$PythonExe
)

. (Join-Path $PSScriptRoot '_lf_env.ps1')

Write-LfHeader 'LingoFuse / Nim binding -- test suite'
Initialize-LfTemp

$script:Results = @()

function Add-Result {
    param([string]$Layer, [string]$Name, [bool]$Ok, [string]$Detail = '')
    $script:Results += [pscustomobject]@{ Layer = $Layer; Name = $Name; Ok = $Ok; Detail = $Detail }
    if ($Ok) { Write-LfOk "$Name $Detail" } else { Write-LfFail "$Name $Detail" }
}

# ---------------------------------------------------------------------------
# Locate the toolchain and the runtime
# ---------------------------------------------------------------------------
$nim = Resolve-LfNim -NimPath $NimPath
$bin = Resolve-LfBinary -BinaryDir $BinaryDir
if (-not $nim) { Write-LfFail 'nim.exe not found; run check_env.ps1'; exit 1 }
if (-not $bin)  { Write-LfFail "$LfDllName not found; run check_env.ps1"; exit 1 }
$gccDir = Resolve-LfGcc -NimExe $nim
if ($gccDir) { $env:PATH = "$gccDir;$env:PATH" }

# ---------------------------------------------------------------------------
# Build (only when needed)
# ---------------------------------------------------------------------------
$needed = @('cross_service', 'cross_node', 'cross_call',
            'test_sys', 'test_datahandle', 'test_io', 'test_errors',
            'test_localcall', 'test_e2e')
$missing = $needed | Where-Object { -not (Test-Path -LiteralPath (Join-Path $LfBuildDir "$_.exe")) }

if ($SkipBuild) {
    if ($missing.Count -gt 0) {
        Write-LfFail "binaries missing and -SkipBuild was given: $($missing -join ', ')"
        exit 1
    }
    Write-LfInfo 'using existing binaries (-SkipBuild)'
} elseif ($missing.Count -gt 0) {
    Write-LfInfo "building missing targets: $($missing -join ', ')"
    & (Join-Path $PSScriptRoot 'build.ps1') -NimPath $nim -BinaryDir $bin
    if ($LASTEXITCODE -ne 0) { Write-LfFail 'build failed'; exit 1 }
} else {
    Write-LfInfo 'binaries are up to date (use -SkipBuild to silence; clean.ps1 to force a rebuild)'
}
[void](Copy-LfRuntime -BinaryDir $bin -TargetDir $LfBuildDir)

# ===========================================================================
# Layer 1: unit tests
# ===========================================================================
Write-LfHeader 'Layer 1 / unit tests'
if ($SkipUnit) {
    Write-LfInfo 'skipped (-SkipUnit)'
} else {
foreach ($t in @('test_sys', 'test_datahandle', 'test_io', 'test_errors', 'test_localcall')) {
    $exe = Join-Path $LfBuildDir "$t.exe"
    $log = Join-Path $LfLogDir "$t.txt"
    $out = & $exe 2>&1
    $code = $LASTEXITCODE
    $out | Set-Content -LiteralPath $log -Encoding UTF8
    $summary = ($out | Select-String -Pattern '^==== ' | Select-Object -Last 1).Line
    if (-not $summary) { $summary = 'no summary line' }
    Add-Result 'unit' $t ($code -eq 0) "($summary)"
}
}

# ===========================================================================
# Layer 2: e2e over real IPC
# ===========================================================================
Write-LfHeader 'Layer 2 / end-to-end over IPC'
if ($SkipE2E) {
    Write-LfInfo 'skipped (-SkipE2E)'
} else {
$ep = 'ipc:nim_e2e'
Stop-LfProcesses
$svcLog = Join-Path $LfLogDir 'e2e_service.txt'
$nodeLog = Join-Path $LfLogDir 'e2e_node.txt'
$svc = $null; $node = $null
try {
    $svc = Start-Process -FilePath (Join-Path $LfBuildDir 'cross_service.exe') `
        -ArgumentList "--endpoint:$ep", '--seconds:60' -WorkingDirectory $LfBuildDir `
        -RedirectStandardOutput $svcLog -RedirectStandardError (Join-Path $LfLogDir 'e2e_service.err.txt') `
        -PassThru -NoNewWindow
    [void](Wait-LfApi -LogFile $svcLog -Pattern 'online' -TimeoutMs 15000)

    $node = Start-Process -FilePath (Join-Path $LfBuildDir 'cross_node.exe') `
        -ArgumentList "--endpoint:$ep", '--seconds:55', '--verbose:0' -WorkingDirectory $LfBuildDir `
        -RedirectStandardOutput $nodeLog -RedirectStandardError (Join-Path $LfLogDir 'e2e_node.err.txt') `
        -PassThru -NoNewWindow
    Start-Sleep -Seconds 5

    $testLog = Join-Path $LfLogDir 'e2e_test.txt'
    $t = Start-Process -FilePath (Join-Path $LfBuildDir 'test_e2e.exe') `
        -ArgumentList "--endpoint:$ep" -WorkingDirectory $LfBuildDir `
        -RedirectStandardOutput $testLog -RedirectStandardError (Join-Path $LfLogDir 'e2e_test.err.txt') `
        -PassThru -NoNewWindow -Wait
    $summary = (Get-Content -LiteralPath $testLog -ErrorAction SilentlyContinue |
                Select-String -Pattern '^==== ' | Select-Object -Last 1).Line
    Add-Result 'e2e' 'test_e2e' ($t.ExitCode -eq 0) "($summary)"
}
finally {
    foreach ($p in @($node, $svc)) { if ($p -and -not $p.HasExited) { $p.Kill() } }
    Stop-LfProcesses
}
}

# ===========================================================================
# Layer 3: cross-language interop
# ===========================================================================
# Every peer demo in the repository hard-codes the endpoint "ipc:cross", so the
# interop scenarios must all use that name and must run strictly one at a time.
# Peers whose stdout is captured through async tasks. PowerShell's Start-Process
# cannot hold stdin open, and several peer demos end with input()/readln(): with
# stdin redirected from a file those calls hit EOF and the process quits before
# the client ever connects. An open, never-written pipe keeps them alive.
$script:PeerPipes = @()

function Start-PeerWithStdin {
    param([string]$FilePath, [string]$ArgList, [string]$WorkDir, [string]$OutFile, [string]$ErrFile)
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $FilePath
    if ($ArgList) { $psi.Arguments = $ArgList }
    $psi.WorkingDirectory = $WorkDir
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.UseShellExecute = $false
    $p = [System.Diagnostics.Process]::Start($psi)
    # Read asynchronously into memory: the pipe never fills up and blocks the
    # peer, and the text is flushed to a log file after the peer is killed.
    $script:PeerPipes += [pscustomobject]@{
        Proc    = $p
        OutTask = $p.StandardOutput.ReadToEndAsync()
        ErrTask = $p.StandardError.ReadToEndAsync()
        OutFile = $OutFile
        ErrFile = $ErrFile
    }
    return $p
}

function Complete-PeerPipes {
    <#
      Kills every peer started by Start-PeerWithStdin and writes its captured
      output to the log file named at start-up. Killing first is intentional:
      these peers run until told to stop, and the async read only completes once
      the process is gone.
    #>
    foreach ($e in $script:PeerPipes) {
        try {
            if (-not $e.Proc.HasExited) { $e.Proc.Kill(); [void]$e.Proc.WaitForExit(3000) }
        } catch { }
        try {
            $null = $e.OutTask.Wait(3000)
            if ($e.OutTask.IsCompleted -and $e.OutTask.Result) {
                Set-Content -LiteralPath $e.OutFile -Value $e.OutTask.Result -Encoding UTF8
            }
            if ($e.ErrTask.IsCompleted -and $e.ErrTask.Result) {
                Set-Content -LiteralPath $e.ErrFile -Value $e.ErrTask.Result -Encoding UTF8
            }
        } catch { }
    }
    $script:PeerPipes = @()
}

function Invoke-InteropScenario {
    <#
      Runs one scenario:
        coordinator + node  ->  client
      and returns $true when the client exited 0 and its log matches a
      scenario-specific success pattern.
    #>
    param(
        [string]$Name,
        [string]$CoordinatorExe,
        [string[]]$CoordinatorArgs,
        [string]$NodeExe,
        [string[]]$NodeArgs,
        [string]$ClientExe,
        [string[]]$ClientArgs,
        [string]$SuccessPattern,
        [int]$NodeWarmupSec = 7,
        [int]$ClientTimeoutSec = 90,
        [string]$NodeWorkDir = ''
    )

    Write-Host ''
    Write-LfInfo "scenario: $Name"
    if ($Only -and $Name -notmatch $Only) {
        Write-LfInfo "skipped by -Only filter"
        return $true
    }
    $safe = ($Name -replace '[^A-Za-z0-9]', '_')
    $cLog = Join-Path $LfLogDir "$safe.coordinator.txt"
    $nLog = Join-Path $LfLogDir "$safe.node.txt"
    $xLog = Join-Path $LfLogDir "$safe.client.txt"
    $pCoord = $null
    try {
        $pCoord = Start-Process -FilePath $CoordinatorExe -ArgumentList $CoordinatorArgs `
            -WorkingDirectory (Split-Path -Parent $CoordinatorExe) `
            -RedirectStandardOutput $cLog -RedirectStandardError (Join-Path $LfLogDir "$safe.coordinator.err.txt") `
            -PassThru -NoNewWindow
        Start-Sleep -Seconds 4

        # Quote each argument that contains whitespace (script paths do).
        $argLine = ''
        if ($NodeArgs -and $NodeArgs.Count -gt 0) {
            $argLine = ($NodeArgs | ForEach-Object {
                if ($_ -match '\s') { '"' + $_ + '"' } else { $_ }
            }) -join ' '
        }
        if (-not $NodeWorkDir) { $NodeWorkDir = Split-Path -Parent $NodeExe }
        $null = Start-PeerWithStdin -FilePath $NodeExe -ArgList $argLine `
            -WorkDir $NodeWorkDir -OutFile $nLog -ErrFile "$nLog.err"
        Start-Sleep -Seconds $NodeWarmupSec

        $pClient = Start-Process -FilePath $ClientExe -ArgumentList $ClientArgs `
            -WorkingDirectory (Split-Path -Parent $ClientExe) `
            -RedirectStandardOutput $xLog -RedirectStandardError "$xLog.err" `
            -PassThru -NoNewWindow

        $timedOut = $false
        if (-not $pClient.WaitForExit($ClientTimeoutSec * 1000)) {
            $timedOut = $true
            try { $pClient.Kill() } catch { }
        }
        $exitCode = if ($timedOut) { -1 } else { $pClient.ExitCode }

        $text = ''
        if (Test-Path -LiteralPath $xLog) { $text = Get-Content -LiteralPath $xLog -Raw -ErrorAction SilentlyContinue }
        $matched = $false
        if ($text -and $SuccessPattern) { $matched = ($text -match $SuccessPattern) }
        $ok = ($exitCode -eq 0) -and $matched
        $detail = "exit=$exitCode" + $(if ($timedOut) { ' TIMEOUT' } else { '' }) + " pattern=$([bool]$matched)"
        Add-Result 'interop' $Name $ok "($detail)"
        return $ok
    }
    finally {
        Complete-PeerPipes
        if ($pCoord -and -not $pCoord.HasExited) { try { $pCoord.Kill() } catch { } }
        Stop-LfProcesses
    }
}

if ($NoInterop) {
    Write-LfHeader 'Layer 3 / cross-language interop (skipped: -NoInterop)'
} else {
    Write-LfHeader 'Layer 3 / cross-language interop'
    $root = Split-Path -Parent $LfRoot
    $nimService = Join-Path $LfBuildDir 'cross_service.exe'
    $nimNode    = Join-Path $LfBuildDir 'cross_node.exe'
    $nimCall    = Join-Path $LfBuildDir 'cross_call.exe'
    $cppNode    = Join-Path $root 'Binary\CrossNode.exe'
    $cppCall    = Join-Path $root 'Binary\CrossCall.exe'
    $cppSvc     = Join-Path $root 'Binary\CrossService.exe'
    $pasNode    = Join-Path $root 'pascal\cross_demo\cross_node.exe'
    $pasCall    = Join-Path $root 'pascal\cross_demo\cross_call.exe'
    $pyNode     = Join-Path $root 'py\cross\cross_node.py'

    if (-not $PythonExe) { $PythonExe = $env:LF_PYTHON }
    if (-not $PythonExe) {
        $cmd = Get-Command python.exe -ErrorAction SilentlyContinue
        if ($cmd) { $PythonExe = $cmd.Source }
    }

    # --- Nim client -> C++ node -----------------------------------------
    if ((Test-Path -LiteralPath $cppNode) -and (Test-Path -LiteralPath $cppSvc)) {
        [void](Invoke-InteropScenario -Name 'NimCall -> CppNode' `
            -CoordinatorExe $cppSvc -CoordinatorArgs @() `
            -NodeExe $cppNode -NodeArgs @() `
            -ClientExe $nimCall -ClientArgs @('--endpoint:ipc:cross', '--rounds:15') `
            -SuccessPattern 'correctness phase passed')
    } else { Add-Result 'interop' 'NimCall -> CppNode' $false '(peer binaries missing)' }

    # --- C++ client -> Nim node -----------------------------------------
    if ((Test-Path -LiteralPath $cppCall) -and (Test-Path -LiteralPath $cppSvc)) {
        [void](Invoke-InteropScenario -Name 'CppCall -> NimNode' `
            -CoordinatorExe $cppSvc -CoordinatorArgs @() `
            -NodeExe $nimNode -NodeArgs @('--endpoint:ipc:cross', '--seconds:30', '--verbose:0') `
            -ClientExe $cppCall -ClientArgs @() `
            -SuccessPattern 'failed\s*:\s*0' -NodeWarmupSec 8)
    } else { Add-Result 'interop' 'CppCall -> NimNode' $false '(peer binaries missing)' }

    # --- Nim client -> Pascal node --------------------------------------
    if ((Test-Path -LiteralPath $pasNode) -and (Test-Path -LiteralPath $cppSvc)) {
        [void](Invoke-InteropScenario -Name 'NimCall -> PascalNode' `
            -CoordinatorExe $cppSvc -CoordinatorArgs @() `
            -NodeExe $pasNode -NodeArgs @() `
            -ClientExe $nimCall -ClientArgs @('--endpoint:ipc:cross', '--rounds:12') `
            -SuccessPattern 'correctness phase passed')
    } else { Add-Result 'interop' 'NimCall -> PascalNode' $false '(peer binaries missing)' }

    # --- Pascal client -> Nim node --------------------------------------
    if ((Test-Path -LiteralPath $pasCall) -and (Test-Path -LiteralPath $nimService)) {
        [void](Invoke-InteropScenario -Name 'PascalCall -> NimNode' `
            -CoordinatorExe $nimService -CoordinatorArgs @('--endpoint:ipc:cross', '--seconds:40') `
            -NodeExe $nimNode -NodeArgs @('--endpoint:ipc:cross', '--seconds:35', '--verbose:0') `
            -ClientExe $pasCall -ClientArgs @() `
            -SuccessPattern '计算结果|发送数据序' -NodeWarmupSec 8)
    } else { Add-Result 'interop' 'PascalCall -> NimNode' $false '(peer binaries missing)' }

    # --- Nim client -> Python node --------------------------------------
    if ((Test-Path -LiteralPath $pyNode) -and $PythonExe -and (Test-Path -LiteralPath $PythonExe)) {
        $env:PATH = "$bin;$env:PATH"
        $env:PYTHONIOENCODING = 'utf-8'
        $env:PYTHONUNBUFFERED = '1'
        [void](Invoke-InteropScenario -Name 'NimCall -> PythonNode' `
            -CoordinatorExe $nimService -CoordinatorArgs @('--endpoint:ipc:cross', '--seconds:50') `
            -NodeExe $PythonExe -NodeArgs @($pyNode) `
            -ClientExe $nimCall -ClientArgs @('--endpoint:ipc:cross', '--rounds:12') `
            -SuccessPattern 'correctness phase passed' -NodeWarmupSec 9 `
            -NodeWorkDir (Split-Path -Parent $pyNode))
    } else {
        Add-Result 'interop' 'NimCall -> PythonNode' $false '(python or py binding missing)'
    }
}

# ===========================================================================
# Summary
# ===========================================================================
Write-LfHeader 'Test summary'
$pass = @($script:Results | Where-Object { $_.Ok }).Count
$fail = @($script:Results | Where-Object { -not $_.Ok }).Count
foreach ($r in $script:Results) {
    $mark = if ($r.Ok) { 'PASS' } else { 'FAIL' }
    $color = if ($r.Ok) { 'Green' } else { 'Red' }
    Write-Host ("  [{0}] {1,-12} {2,-26} {3}" -f $mark, $r.Layer, $r.Name, $r.Detail) -ForegroundColor $color
}
Write-Host ''
Write-Host ("  layers: {0} passed, {1} failed" -f $pass, $fail) -ForegroundColor White

if ($fail -gt 0) {
    Write-LfFail 'suite FAILED'
    exit 1
}
Write-LfOk 'suite PASSED'
exit 0
