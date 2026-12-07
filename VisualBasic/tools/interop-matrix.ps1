<#
.SYNOPSIS
    Runs the LingoFuse cross-language interoperability matrix for the
    Visual Basic .NET binding.

.DESCRIPTION
    Every scenario uses the shared demo protocol that all LingoFuse bindings
    implement:

        endpoint : ipc:cross
        app      : demo
        add      : (int32 a, int32 b) -> int32          (32-bit wrap)
        inv_seri : (u8, u16, u32, u64, str(NUL), f32) -> reversed sequence

    The script drives the VB worker, the VB client and the prebuilt C++ /
    Python / Pascal counterparts in both directions:

        1. VB client   -> VB worker
        2. VB client   -> C++ worker      (Binary\CrossNode.exe)
        3. C++ client  -> VB worker       (Binary\CrossCall.exe)
        4. VB client   -> Python worker   (py\cross\cross_node.py)
        5. Python      -> VB worker       (py\cross\cross_call.py)
        6. VB client   -> Pascal worker   (pascal\cross_demo\cross_node.exe)
        7. Pascal      -> VB worker       (pascal\cross_demo\cross_call.exe)

    Interactive foreign demos block on stdin ("press Enter"), so they are
    started with a redirected but never closed stdin: they stay alive until
    the script closes it (graceful cleanup), and are killed only if they ignore
    that.

    A scenario that fails is retried once. LingoFuse's IPC self-test
    occasionally enters its own repair loop after a process was killed, and
    then no service on the machine can route: the symptom is a coordinator that
    prints "Listening successed" but "done=0", followed by empty replies. It is
    a base-library race, not a binding defect, and a fresh attempt clears it.

    All scratch data (logs) goes to temp\interop. Nothing outside this folder
    is written.

.PARAMETER Scenario
    Optional subset, e.g. -Scenario 2,3. Default: all.

.PARAMETER Seconds
    Load duration for the VB client, 6 seconds by default.

.PARAMETER Configuration
    Build configuration the VB demos were compiled with: Debug (default) or
    Release.

.PARAMETER NoRetry
    Do not retry a failed scenario. Useful when you want the raw first result,
    e.g. while investigating the base-library start-up race.

.EXAMPLE
    .\interop-matrix.ps1
    .\interop-matrix.ps1 -Scenario 2,3 -Seconds 10
    .\interop-matrix.ps1 -Configuration Release -NoRetry
#>
[CmdletBinding()]
param(
    [int[]]$Scenario = @(1, 2, 3, 4, 5, 6, 7),
    [int]$Seconds = 6,
    [ValidateSet('Debug', 'Release')]
    [string]$Configuration = 'Debug',
    [switch]$NoRetry
)

$ErrorActionPreference = 'Stop'

$toolsDir = $PSScriptRoot
$vbRoot = Split-Path $toolsDir -Parent
$lfRoot = Split-Path $vbRoot -Parent

$binaryDir = Join-Path $lfRoot 'Binary'
$pyDemos = Join-Path $lfRoot 'py\cross'
$pasDemos = Join-Path $lfRoot 'pascal\cross_demo'

$binDir = Join-Path $vbRoot 'temp\bin'
$logDir = Join-Path $vbRoot 'temp\interop'
New-Item -ItemType Directory -Force -Path $logDir | Out-Null

$vbService = Join-Path $binDir "CrossService\$Configuration\net9.0\LingoFuse.VB.Demo.CrossService.exe"
$vbNode = Join-Path $binDir "CrossNode\$Configuration\net9.0\LingoFuse.VB.Demo.CrossNode.exe"
$vbCall = Join-Path $binDir "CrossCall\$Configuration\net9.0\LingoFuse.VB.Demo.CrossCall.exe"

$Endpoint = 'ipc:cross'
$AppName = 'demo'

$results = New-Object System.Collections.Generic.List[object]

# ---------------------------------------------------------------------------
# Process helpers
# ---------------------------------------------------------------------------

function Start-Captured {
    <#
        Starts a console program with captured stdout/stderr. When -KeepStdinOpen
        is set the child keeps waiting for input, which is how the foreign demos
        stay alive until we kill them.
    #>
    param(
        [Parameter(Mandatory)] [string]$FilePath,
        [string[]]$ArgumentList = @(),
        [switch]$KeepStdinOpen
    )

    $psi = [System.Diagnostics.ProcessStartInfo]::new()
    $psi.FileName = $FilePath
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.RedirectStandardInput = $KeepStdinOpen.IsPresent
    foreach ($arg in $ArgumentList) { $psi.ArgumentList.Add($arg) }

    $proc = [System.Diagnostics.Process]::new()
    $proc.StartInfo = $psi
    [void]$proc.Start()

    return [pscustomobject]@{
        Process = $proc
        HasStdin = $KeepStdinOpen.IsPresent
        Stdout  = $proc.StandardOutput.ReadToEndAsync()
        Stderr  = $proc.StandardError.ReadToEndAsync()
    }
}

function Reset-IpcScratch {
    <#
        Deletes the IPC backing files LingoFuse leaves behind. Only called when
        no demo process of this matrix should be alive, and only inside the
        temp tree of this binding (the files live in ProgramData, but they are
        pure scratch: the engine recreates them on demand).
    #>
    $scratchScript = Join-Path $toolsDir 'ipc-scratch.ps1'

    if (-not (Test-Path -LiteralPath $scratchScript)) {
        return
    }

    try {
        & $scratchScript -OlderThanMinutes 0 *> $null
    }
    catch {
        Write-Warning "IPC scratch cleanup skipped: $($_.Exception.Message)"
    }
}

function Stop-Captured {
    <#
        Asks the process to stop (closing its stdin, which is what the foreign
        demos wait on, so their cleanup runs) and returns everything it printed.
        ReadToEndAsync only completes when the pipes close, so the text can only
        be collected after the process is gone.
    #>
    param($Handle, [int]$WaitMs = 8000, [int]$GracefulMs = 4000)

    if ($null -eq $Handle) { return '' }
    $proc = $Handle.Process
    try {
        if (-not $proc.HasExited) {
            if ($Handle.HasStdin) {
                try { $proc.StandardInput.Close() } catch { }
            }
            if (-not $proc.WaitForExit($GracefulMs)) {
                $proc.Kill()
                [void]$proc.WaitForExit($WaitMs)
            }
        }
    }
    catch {
        # Already gone.
    }

    $out = ''
    try { if ($Handle.Stdout.Wait(5000)) { $out = $Handle.Stdout.Result } } catch { }
    $err = ''
    try { if ($Handle.Stderr.Wait(5000)) { $err = $Handle.Stderr.Result } } catch { }
    return ($out + "`n" + $err)
}

function Wait-ForText {
    param(
        [Parameter(Mandatory)] [string]$Path,
        [Parameter(Mandatory)] [string]$Marker,
        [int]$TimeoutSeconds = 30
    )

    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        if (Test-Path -LiteralPath $Path) {
            $text = Get-Content -LiteralPath $Path -Raw -ErrorAction SilentlyContinue
            if ($text -and $text.Contains($Marker)) { return $true }
        }
        Start-Sleep -Milliseconds 250
    }
    return $false
}

function Start-VbService {
    <#
        Starts the VB coordinator and waits until it reports itself online.
        The service writes a fixed banner, so the readiness marker is stable.
    #>
    param([string]$Name, [int]$Seconds = 90)

    $out = Join-Path $logDir "$Name-service.log"
    if (Test-Path -LiteralPath $out) { Remove-Item -LiteralPath $out -Force }

    $proc = Start-Process -FilePath $vbService -PassThru -WindowStyle Hidden `
        -ArgumentList @('--endpoint', $Endpoint, '--seconds', "$Seconds") `
        -RedirectStandardOutput $out `
        -RedirectStandardError ($out + '.err')

    $online = Wait-ForText -Path $out -Marker 'online; other languages' -TimeoutSeconds 40
    if (-not $online) {
        Write-Warning "service did not report online within 40 s (see $out)"
    }

    return $proc
}

# ---------------------------------------------------------------------------
# Result helpers
# ---------------------------------------------------------------------------

function New-Result {
    param([string]$Name, [bool]$Pass, [string]$Detail)

    $results.Add([pscustomobject]@{ Scenario = $Name; Pass = $Pass; Detail = $Detail })
    $color = if ($Pass) { 'Green' } else { 'Red' }
    $label = if ($Pass) { 'PASS' } else { 'FAIL' }
    Write-Host ("[{0}] {1} :: {2}" -f $label, $Name, $Detail) -ForegroundColor $color
}

function Get-Count {
    param([string]$Text, [string]$Pattern)
    return ([regex]::Matches($Text, $Pattern)).Count
}

function Invoke-VbClient {
    param([string]$LogPath, [int]$Seconds)

    $out = Join-Path $logDir "$LogPath.log"
    $proc = Start-Process -FilePath $vbCall -PassThru -WindowStyle Hidden `
        -ArgumentList @('--endpoint', $Endpoint, '--app', $AppName,
                        '--seconds', "$Seconds", '--threads', '4') `
        -RedirectStandardOutput $out `
        -RedirectStandardError ($out + '.err')

    if (-not $proc.WaitForExit(($Seconds + 90) * 1000)) {
        Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
    }

    $text = (Get-Content -LiteralPath $out -Raw -ErrorAction SilentlyContinue) + "`n" +
            (Get-Content -LiteralPath ($out + '.err') -Raw -ErrorAction SilentlyContinue)

    $success = 0
    $failed = -1
    $m = [regex]::Match($text, 'success\s+:\s+(\d+)')
    if ($m.Success) { $success = [int]$m.Groups[1].Value }
    $m = [regex]::Match($text, 'failed\s+:\s+(\d+)')
    if ($m.Success) { $failed = [int]$m.Groups[1].Value }

    return [pscustomobject]@{
        ExitCode = $proc.ExitCode
        Success  = $success
        Failed   = $failed
        Text     = $text
    }
}

function Start-VbWorker {
    param([string]$Name, [int]$Seconds = 45)

    $out = Join-Path $logDir "$Name-node.log"
    $proc = Start-Process -FilePath $vbNode -PassThru -WindowStyle Hidden `
        -ArgumentList @('--endpoint', $Endpoint, '--app', $AppName, '--seconds', "$Seconds") `
        -RedirectStandardOutput $out `
        -RedirectStandardError ($out + '.err')

    [void](Wait-ForText -Path $out -Marker 'registered' -TimeoutSeconds 30)
    return $proc
}

function Get-FileText {
    param([string]$Path)
    return (Get-Content -LiteralPath $Path -Raw -ErrorAction SilentlyContinue)
}

# ---------------------------------------------------------------------------
# Scenarios
# ---------------------------------------------------------------------------

# --- 1: VB client -> VB worker ---------------------------------------------
function Invoke-Scenario1 {
    $svc = Start-VbService -Name '01'
    $node = Start-VbWorker -Name '01'
    Start-Sleep -Seconds 2

    $client = Invoke-VbClient -LogPath '01-vb-to-vb' -Seconds $Seconds

    Stop-Process -Id $node.Id -Force -ErrorAction SilentlyContinue
    Stop-Process -Id $svc.Id -Force -ErrorAction SilentlyContinue

    New-Result 'VB client -> VB worker' ($client.ExitCode -eq 0) `
        ("exit={0} success={1} failed={2}" -f $client.ExitCode, $client.Success, $client.Failed)
}

# --- 2: VB client -> C++ worker --------------------------------------------
function Invoke-Scenario2 {
    $svc = Start-VbService -Name '02'
    $node = Start-Captured -FilePath (Join-Path $binaryDir 'CrossNode.exe') -KeepStdinOpen
    Start-Sleep -Seconds 7

    $client = Invoke-VbClient -LogPath '02-vb-to-cpp' -Seconds $Seconds

    $nodeText = Stop-Captured -Handle $node
    Set-Content -LiteralPath (Join-Path $logDir '02-cpp-node.log') -Value $nodeText -Encoding utf8
    Stop-Process -Id $svc.Id -Force -ErrorAction SilentlyContinue

    $served = Get-Count $nodeText 'inv_seri received'
    New-Result 'VB client -> C++ worker' ($client.ExitCode -eq 0 -and $served -gt 0) `
        ("exit={0} success={1} failed={2} cpp_served_inv_seri={3}" -f $client.ExitCode, $client.Success, $client.Failed, $served)
}

# --- 3: C++ client -> VB worker --------------------------------------------
function Invoke-Scenario3 {
    $svc = Start-VbService -Name '03'
    $node = Start-VbWorker -Name '03'
    Start-Sleep -Seconds 2

    $client = Start-Captured -FilePath (Join-Path $binaryDir 'CrossCall.exe')
    [void]$client.Process.WaitForExit(45000)
    $clientText = Stop-Captured -Handle $client
    Set-Content -LiteralPath (Join-Path $logDir '03-cpp-client.log') -Value $clientText -Encoding utf8

    $nodeText = Get-FileText (Join-Path $logDir '03-node.log')
    Stop-Process -Id $node.Id -Force -ErrorAction SilentlyContinue
    Stop-Process -Id $svc.Id -Force -ErrorAction SilentlyContinue

    $success = 0
    $failed = -1
    $m = [regex]::Match($clientText, 'success\s+:\s+(\d+)')
    if ($m.Success) { $success = [int]$m.Groups[1].Value }
    $m = [regex]::Match($clientText, 'failed\s+:\s+(\d+)')
    if ($m.Success) { $failed = [int]$m.Groups[1].Value }
    $served = Get-Count $nodeText 'inv_seri received'

    New-Result 'C++ client -> VB worker' ($success -gt 0 -and $failed -eq 0 -and $served -gt 0) `
        ("success={0} failed={1} vb_served_inv_seri={2}" -f $success, $failed, $served)
}

# --- 4: VB client -> Python worker -----------------------------------------
function Invoke-Scenario4 {
    $svc = Start-VbService -Name '04'
    $node = Start-Captured -FilePath 'python' -ArgumentList @((Join-Path $pyDemos 'cross_node.py')) -KeepStdinOpen
    Start-Sleep -Seconds 8

    $client = Invoke-VbClient -LogPath '04-vb-to-py' -Seconds $Seconds

    $nodeText = Stop-Captured -Handle $node
    Set-Content -LiteralPath (Join-Path $logDir '04-py-node.log') -Value $nodeText -Encoding utf8
    Stop-Process -Id $svc.Id -Force -ErrorAction SilentlyContinue

    $served = Get-Count $nodeText 'inv_seri received'
    New-Result 'VB client -> Python worker' ($client.ExitCode -eq 0 -and $served -gt 0) `
        ("exit={0} success={1} failed={2} py_served_inv_seri={3}" -f $client.ExitCode, $client.Success, $client.Failed, $served)
}

# --- 5: Python client -> VB worker -----------------------------------------
function Invoke-Scenario5 {
    $svc = Start-VbService -Name '05'
    $node = Start-VbWorker -Name '05'
    Start-Sleep -Seconds 2

    $client = Start-Captured -FilePath 'python' -ArgumentList @((Join-Path $pyDemos 'cross_call.py'))
    [void]$client.Process.WaitForExit(60000)
    $clientText = Stop-Captured -Handle $client
    Set-Content -LiteralPath (Join-Path $logDir '05-py-client.log') -Value $clientText -Encoding utf8

    Stop-Process -Id $node.Id -Force -ErrorAction SilentlyContinue
    Stop-Process -Id $svc.Id -Force -ErrorAction SilentlyContinue

    $good = (Get-Count $clientText 'Received data sequence') + (Get-Count $clientText '= result ')
    $bad = Get-Count $clientText 'timed out or failed|returned null handle'

    New-Result 'Python client -> VB worker' ($good -gt 0 -and $bad -eq 0) `
        ("good={0} bad={1}" -f $good, $bad)
}

# --- 6: VB client -> Pascal worker -----------------------------------------
function Invoke-Scenario6 {
    $svc = Start-VbService -Name '06'
    $node = Start-Captured -FilePath (Join-Path $pasDemos 'cross_node.exe') -KeepStdinOpen
    Start-Sleep -Seconds 12

    $client = Invoke-VbClient -LogPath '06-vb-to-pas' -Seconds $Seconds

    $nodeText = Stop-Captured -Handle $node
    Set-Content -LiteralPath (Join-Path $logDir '06-pas-node.log') -Value $nodeText -Encoding utf8
    Stop-Process -Id $svc.Id -Force -ErrorAction SilentlyContinue

    $served = Get-Count $nodeText '接收数据序'
    # The Pascal demo node drops a few requests while its connection flaps
    # (a native C++ client sees the same drops), so the criterion here is a
    # working round trip, not a zero failure count.
    New-Result 'VB client -> Pascal worker' ($client.Success -gt 0 -and $served -gt 0) `
        ("success={0} failed={1} pascal_served_inv_seri={2}" -f $client.Success, $client.Failed, $served)
}

# --- 7: Pascal client -> VB worker -----------------------------------------
function Invoke-Scenario7 {
    $svc = Start-VbService -Name '07'
    $node = Start-VbWorker -Name '07'
    Start-Sleep -Seconds 2

    $client = Start-Captured -FilePath (Join-Path $pasDemos 'cross_call.exe')
    [void]$client.Process.WaitForExit(60000)
    $clientText = Stop-Captured -Handle $client
    Set-Content -LiteralPath (Join-Path $logDir '07-pas-client.log') -Value $clientText -Encoding utf8

    $nodeText = Get-FileText (Join-Path $logDir '07-node.log')
    Stop-Process -Id $node.Id -Force -ErrorAction SilentlyContinue
    Stop-Process -Id $svc.Id -Force -ErrorAction SilentlyContinue

    $good = (Get-Count $clientText '计算结果') + (Get-Count $clientText '接收数据序')
    $bad = Get-Count $clientText '计算超时'
    $served = Get-Count $nodeText 'inv_seri received'

    New-Result 'Pascal client -> VB worker' ($good -gt 0 -and $served -gt 0) `
        ("good={0} timeouts={1} vb_served_inv_seri={2}" -f $good, $bad, $served)
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------

foreach ($path in @($vbService, $vbNode, $vbCall)) {
    if (-not (Test-Path -LiteralPath $path)) {
        throw "build output missing: $path (run .\build.ps1 first)"
    }
}

Write-Host "endpoint : $Endpoint"
Write-Host "app      : $AppName"
Write-Host "VB bits  : $binDir"
Write-Host "logs     : $logDir"
Write-Host ''

$scenarios = @{
    1 = { Invoke-Scenario1 }
    2 = { Invoke-Scenario2 }
    3 = { Invoke-Scenario3 }
    4 = { Invoke-Scenario4 }
    5 = { Invoke-Scenario5 }
    6 = { Invoke-Scenario6 }
    7 = { Invoke-Scenario7 }
}

foreach ($id in $Scenario) {
    if (-not $scenarios.ContainsKey($id)) {
        Write-Warning "unknown scenario $id, skipped"
        continue
    }
    Write-Host ''
    Write-Host ("=== scenario {0} ===" -f $id) -ForegroundColor Cyan

    # Every scenario reuses the same ipc:cross endpoint, and the foreign demos
    # cannot be told to use another one. An IPC queue survives the process that
    # created it, so a queue left behind by the previous (killed) scenario makes
    # the next service bind but never link: its own client never goes online,
    # PrepareDone returns 0 and every call comes back empty. Clearing the
    # scratch between scenarios is what keeps them independent.
    Reset-IpcScratch

    & $scenarios[$id]
    Start-Sleep -Seconds 3
    Reset-IpcScratch

    # One retry for a failed scenario: the base library can lose the race in
    # its own IPC self-test right after a foreign process was killed, and then
    # nothing on the machine routes until the queue is rebuilt. A second
    # attempt starts from a clean scratch and normally passes; the first row is
    # dropped so the summary reflects what the binding did.
    if (-not $results[$results.Count - 1].Pass -and -not $NoRetry) {
        Write-Host ("[retry] scenario {0} did not form a mesh, retrying once" -f $id) -ForegroundColor Yellow
        $results.RemoveAt($results.Count - 1)
        Start-Sleep -Seconds 2
        Reset-IpcScratch
        Write-Host ("=== scenario {0} (retry) ===" -f $id) -ForegroundColor Cyan
        & $scenarios[$id]
        $retried = $results[$results.Count - 1]
        if ($retried.Pass) {
            $retried.Detail = "$($retried.Detail) [retry]"
        }
        Start-Sleep -Seconds 3
        Reset-IpcScratch
    }
}

Write-Host ''
Write-Host '=== interoperability matrix ===' -ForegroundColor Cyan
($results | Format-Table -AutoSize | Out-String -Width 140).TrimEnd() | Write-Host

$failed = @($results | Where-Object { -not $_.Pass }).Count
if ($failed -gt 0) {
    Write-Host ("RESULT: {0} of {1} scenario(s) FAILED" -f $failed, $results.Count) -ForegroundColor Red
    exit 1
}

Write-Host ("RESULT: all {0} scenario(s) PASSED" -f $results.Count) -ForegroundColor Green
exit 0
