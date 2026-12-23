# =============================================================================
# test.ps1 -- full test suite for the MoonBit LingoFuse binding.
#
# Steps (each prints [PASS]/[FAIL], a summary follows):
#   1. unit tests (in-process, no network)
#   2. MoonBit service + MoonBit node + MoonBit client (end-to-end over IPC)
#   3. MoonBit client <-> C++ node      (prebuilt Binary\CrossNode.exe)
#   4. MoonBit client <-> Pascal node   (pascal\cross_demo\cross_node.exe)
#   5. MoonBit client <-> Python node   (py\cross\cross_node.py)
#   6. MoonBit node   <-> Pascal caller (pascal\cross_demo\cross_call.exe, 10 s)
#   7. MoonBit node   <-> C++ caller    (Binary\CrossCall.exe, 10 s load test)
#
# All scratch output goes to <temp>\lf\moonbit\logs. Exit code 0 = all passed.
# =============================================================================
param(
    [switch]$SkipBuild,
    [switch]$Quick,
    [string]$MoonPath,
    [string]$BinaryDir
)

. (Join-Path $PSScriptRoot '_lf_env.ps1')
Initialize-LfTempDirs

$results = [System.Collections.Generic.List[object]]::new()
function Add-Result([string]$Name, [bool]$Ok, [string]$Detail = '') {
    $results.Add([pscustomobject]@{ Name = $Name; Ok = $Ok; Detail = $Detail })
    if ($Ok) { Write-LfOk "$Name $Detail" } else { Write-LfFail "$Name $Detail" }
}

if (-not $SkipBuild) {
    & (Join-Path $PSScriptRoot 'build.ps1') -MoonPath $MoonPath -BinaryDir $BinaryDir | Out-Host
    if ($LASTEXITCODE -ne 0) { Write-LfFail 'build failed'; exit 1 }
}

$rt = Resolve-LfRuntimeDir -BinaryDir $BinaryDir
if (-not $rt) { Write-LfFail 'runtime not found'; exit 1 }
$env:LF_RUNTIME = $rt
$repo = Split-Path -Parent $LfRoot
$svcExe  = Join-Path $LfBuildDir 'cross_service.exe'
$nodeExe = Join-Path $LfBuildDir 'cross_node.exe'
$callExe = Join-Path $LfBuildDir 'cross_call.exe'
$unitExe = Join-Path $LfBuildDir 'test_unit.exe'

if (-not (Test-Path -LiteralPath $unitExe)) { Write-LfFail 'binaries missing; run build.ps1'; exit 1 }

Write-LfHeader '1) unit tests'
$unitOut = (& $unitExe $rt 2>&1 | Out-String)
$unitLine = ($unitOut -split "`r?`n" | Where-Object { $_ -match '\[RESULT\]' } | Select-Object -Last 1)
Set-Content -LiteralPath (Join-Path $LfLogDir 'unit.out') -Value $unitOut -Encoding UTF8
$unitOk = ($LASTEXITCODE -eq 0) -and ($unitLine -match 'failed=0')
Add-Result 'unit-tests' $unitOk $unitLine

function Test-MoonClientAgainstNode {
    param([string]$Name, [scriptblock]$StartService, [scriptblock]$StartNode, [scriptblock]$StopAll)
    Stop-LfDemoProcesses; Start-Sleep -Milliseconds 500
    $procs = @()
    try {
        $procs += (& $StartService)
        Start-Sleep -Milliseconds 800
        $procs += (& $StartNode)
        Start-Sleep -Seconds 4
        $out = (& $callExe 'ipc:cross' 'demo' $rt 2>&1 | Out-String)
        $line = ($out -split "`r?`n" | Where-Object { $_ -match '\[RESULT\]' } | Select-Object -Last 1)
        $ok = ($LASTEXITCODE -eq 0) -and ($line -match 'failed=0')
        Set-Content -LiteralPath (Join-Path $LfLogDir ($Name + '.client.log')) -Value $out -Encoding UTF8
        Add-Result $Name $ok $line
    } catch {
        Add-Result $Name $false $_.Exception.Message
    } finally {
        foreach ($p in $procs) { Stop-LfPeer -Process $p -Graceful }
        Stop-LfDemoProcesses
        Start-Sleep -Milliseconds 500
    }
}

Write-LfHeader '2) MoonBit <-> MoonBit end-to-end'
Test-MoonClientAgainstNode -Name 'moonbit-client-vs-moonbit-node' `
    -StartService { Start-LfFilePeer -FileName $svcExe -Arguments "ipc:cross $rt" -WorkingDirectory $LfBuildDir -LogName 'mb_service' } `
    -StartNode    { Start-LfFilePeer -FileName $nodeExe -Arguments "ipc:cross demo 1 $rt" -WorkingDirectory $LfBuildDir -LogName 'mb_node' }

if (-not $Quick) {
    Write-LfHeader '3) MoonBit client <-> C++ node'
    Test-MoonClientAgainstNode -Name 'moonbit-client-vs-cpp-node' `
        -StartService { Start-LfPeer -FileName (Join-Path $repo 'Binary\CrossService.exe') -WorkingDirectory (Join-Path $repo 'Binary') } `
        -StartNode    { Start-LfPeer -FileName (Join-Path $repo 'Binary\CrossNode.exe') -WorkingDirectory (Join-Path $repo 'Binary') }

    Write-LfHeader '4) MoonBit client <-> Pascal node'
    $pdir = Join-Path $repo 'pascal\cross_demo'
    Test-MoonClientAgainstNode -Name 'moonbit-client-vs-pascal-node' `
        -StartService { Start-LfPeer -FileName (Join-Path $pdir 'cross_service.exe') -WorkingDirectory $pdir } `
        -StartNode    { Start-LfPeer -FileName (Join-Path $pdir 'cross_node.exe') -WorkingDirectory $pdir }

    Write-LfHeader '5) MoonBit client <-> Python node'
    $py = $env:LF_PYTHON
    if (-not $py) { $c = Get-Command python.exe -ErrorAction SilentlyContinue; if ($c) { $py = $c.Source } }
    if ($py) {
        $pyDir = Join-Path $repo 'py\cross'
        Test-MoonClientAgainstNode -Name 'moonbit-client-vs-python-node' `
            -StartService { Start-LfFilePeer -FileName $svcExe -Arguments "ipc:cross $rt" -WorkingDirectory $LfBuildDir -LogName 'py_service' } `
            -StartNode    { Start-LfPeer -FileName $py -Arguments 'cross_node.py' -WorkingDirectory $pyDir -EnvVars @{ 'PYTHONIOENCODING' = 'utf-8' } }
    } else {
        Write-LfWarn 'Python interpreter not found; skipping Python node interop'
    }

    Write-LfHeader '6) MoonBit node <-> Pascal caller (10 s)'
    Stop-LfDemoProcesses; Start-Sleep -Milliseconds 500
    $svc = Start-LfFilePeer -FileName $svcExe -Arguments "ipc:cross $rt" -WorkingDirectory $LfBuildDir -LogName 'pascal_svc'
    Start-Sleep -Milliseconds 800
    $node = Start-LfFilePeer -FileName $nodeExe -Arguments "ipc:cross demo 0 $rt" -WorkingDirectory $LfBuildDir -LogName 'pascal_node'
    Start-Sleep -Seconds 4
    $pOut = Join-Path $LfLogDir 'pascal_call.out'
    $pcall = Start-Process -FilePath (Join-Path $pdir 'cross_call.exe') -WorkingDirectory $pdir -PassThru -WindowStyle Hidden -RedirectStandardOutput $pOut
    $null = $pcall.WaitForExit(30000)
    if (-not $pcall.HasExited) { $pcall.Kill() }
    Start-Sleep -Milliseconds 800
    $ptext = if (Test-Path -LiteralPath $pOut) { Get-Content -LiteralPath $pOut -Raw } else { '' }
    $hasInv = $ptext -match '"hello world"'
    $addOk = $false
    $addCount = 0
    foreach ($m in [regex]::Matches($ptext, 'a\((\d+)\)\+b\((\d+)\)"\s*=\s*[^\r\n]*?(\d+)\s*\(')) {
        $addCount++
        $a = [int64]$m.Groups[1].Value; $b = [int64]$m.Groups[2].Value; $r = [int64]$m.Groups[3].Value
        if ($a + $b -eq $r) { $addOk = $true }
    }
    Add-Result 'pascal-caller-vs-moonbit-node' ($hasInv -and $addOk) ("inv_seri=$hasInv add_sums=$addCount valid=$addOk")
    Stop-LfPeer -Process $node; Stop-LfPeer -Process $svc; Stop-LfDemoProcesses

    Write-LfHeader '7) MoonBit node <-> C++ caller (10 s load test)'
    Stop-LfDemoProcesses; Start-Sleep -Milliseconds 500
    $svc = Start-LfFilePeer -FileName $svcExe -Arguments "ipc:cross $rt" -WorkingDirectory $LfBuildDir -LogName 'cpp_svc'
    Start-Sleep -Milliseconds 800
    $node = Start-LfFilePeer -FileName $nodeExe -Arguments "ipc:cross demo 0 $rt" -WorkingDirectory $LfBuildDir -LogName 'cpp_node'
    Start-Sleep -Seconds 4
    $cOut = Join-Path $LfLogDir 'cpp_call.out'
    $ccall = Start-Process -FilePath (Join-Path $repo 'Binary\CrossCall.exe') -WorkingDirectory (Join-Path $repo 'Binary') -PassThru -WindowStyle Hidden -RedirectStandardOutput $cOut
    Start-Sleep -Seconds 15
    if (-not $ccall.HasExited) { $ccall.Kill() }
    Start-Sleep -Milliseconds 500
    $ctext = if (Test-Path -LiteralPath $cOut) { Get-Content -LiteralPath $cOut -Raw } else { '' }
    $success = 0
    if ($ctext -match 'success\s*:\s*(\d+)') { $success = [int]$Matches[1] }
    $failedCalls = -1
    if ($ctext -match 'failed\s*:\s*(\d+)') { $failedCalls = [int]$Matches[1] }
    $total = $success + [Math]::Max($failedCalls, 0)
    $rate = if ($total -gt 0) { $success / $total } else { 0 }
    Add-Result 'cpp-caller-vs-moonbit-node' (($success -gt 0) -and ($rate -ge 0.85)) ("success=$success failed=$failedCalls rate={0:P1} (native baseline ~94%)" -f $rate)
    Stop-LfPeer -Process $node; Stop-LfPeer -Process $svc; Stop-LfDemoProcesses
}

Write-LfHeader 'Test summary'
$passed = @($results | Where-Object { $_.Ok }).Count
$failed = @($results | Where-Object { -not $_.Ok }).Count
foreach ($r in $results) { Write-Host ("  {0,-36} {1} {2}" -f $r.Name, $(if ($r.Ok) { 'PASS' } else { 'FAIL' }), $r.Detail) }
if ($failed -eq 0) { Write-LfOk "all $passed test group(s) passed"; exit 0 }
else { Write-LfFail "$failed of $($passed + $failed) test group(s) failed"; exit 1 }