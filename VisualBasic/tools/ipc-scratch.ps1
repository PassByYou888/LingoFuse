<#
.SYNOPSIS
    Reports or deletes the shared-memory scratch files that LingoFuse leaves
    behind in the boost::interprocess data directory.

.DESCRIPTION
    z_ipc (the IPC transport under LingoFuse) creates one large shared-memory
    file per service queue inside

        %ProgramData%\boost_interprocess\<version>\

    Each file is roughly 335 MB. The file is NOT removed when the owning
    process exits, so every "PrepareService" call leaks one file. After a few
    dozen service starts the system drive is full and every new service fails
    with

        [IPC] Failed to create server - check system logs or queue permissions
        [IPC] Server appears deadlocked (timeout), entering repair mode...

    This script deletes only files older than -OlderThanMinutes (default 10)
    so a queue that is still alive cannot be removed by accident; files that
    are mapped by a running process cannot be deleted anyway and are skipped.

.PARAMETER OlderThanMinutes
    Age threshold in minutes. Use a larger value when long running services
    are expected on this machine.

.PARAMETER List
    Only report, do not delete anything.

.EXAMPLE
    .\ipc-scratch.ps1 -List
    .\ipc-scratch.ps1 -OlderThanMinutes 30
#>
[CmdletBinding()]
param(
    [int]$OlderThanMinutes = 10,
    [switch]$List
)

$ErrorActionPreference = 'Stop'

$root = Join-Path $env:ProgramData 'boost_interprocess'
if (-not (Test-Path -LiteralPath $root)) {
    Write-Host "no scratch directory at $root"
    exit 0
}

$all = Get-ChildItem -LiteralPath $root -Recurse -File -Force -ErrorAction SilentlyContinue
if ($null -eq $all -or $all.Count -eq 0) {
    Write-Host 'scratch directory is empty.'
    exit 0
}

$totalBytes = ($all | Measure-Object -Property Length -Sum).Sum
Write-Host ("scratch files : {0}" -f $all.Count)
Write-Host ("scratch size  : {0:N2} GB" -f ($totalBytes / 1GB))

if ($List) {
    $all |
        Sort-Object LastWriteTime |
        Select-Object LastWriteTime, @{n = 'MB'; e = { [math]::Round($_.Length / 1MB, 1) } }, Name |
        Format-Table -AutoSize
    exit 0
}

$cutoff = (Get-Date).AddMinutes(-$OlderThanMinutes)
$stale = $all | Where-Object { $_.LastWriteTime -lt $cutoff }

if (-not $stale -or $stale.Count -eq 0) {
    Write-Host "nothing older than $OlderThanMinutes minute(s); nothing deleted."
    exit 0
}

$deleted = 0
$freed = 0L
$skipped = 0

foreach ($file in $stale) {
    try {
        Remove-Item -LiteralPath $file.FullName -Force -ErrorAction Stop
        $deleted++
        $freed += $file.Length
    }
    catch {
        # Still mapped by a live process: leave it alone.
        $skipped++
    }
}

Write-Host ("deleted       : {0} file(s), {1:N2} GB" -f $deleted, ($freed / 1GB))
if ($skipped -gt 0) {
    Write-Host ("skipped       : {0} file(s) still in use" -f $skipped)
}

$drive = Get-PSDrive -Name ($root.Substring(0, 1))
Write-Host ("free on {0}:      : {1:N2} GB" -f $drive.Name, ($drive.Free / 1GB))

exit 0
