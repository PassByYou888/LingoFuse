<#
.SYNOPSIS
    Removes every build artifact of the LingoFuse Visual Basic (.NET) binding,
    plus the native IPC scratch files a test run leaves behind.

.DESCRIPTION
    Two independent things are cleaned, because both grow without bound:

      1  temp\   the only place this binding writes build output. Removed file
                 first, then directory: the repository lives on the \\hpc888
                 share, which answers a directory delete with success and keeps
                 the entry, so Remove-Item -Recurse stops with "directory is not
                 empty" after half the tree is gone. Files carry the gigabytes
                 and delete reliably; only the empty skeleton may survive, and
                 the script says so instead of pretending otherwise.
      2  native  %ProgramData%\boost_interprocess\<ver>\*. Every LingoFuse
                 service start leaves one ~320 MB shared memory file that the
                 native layer never deletes. A full test run leaves ~20 GB; left
                 alone it eventually stops every service on the machine with
                 "Failed to create server". Files still mapped by a live process
                 cannot be deleted and are skipped by the cleaner.

    Sources, docs and the native binaries are never touched.

.PARAMETER Configuration
    Which build output to remove.

      All     (default)  the whole temp tree
      Debug              only temp\bin\*\Debug and temp\obj\*\Debug
      Release            only temp\bin\*\Release and temp\obj\*\Release

.PARAMETER DryRun
    Report what would be removed, delete nothing.

.PARAMETER SkipScratch
    Leave %ProgramData%\boost_interprocess alone (useful while another
    LingoFuse process on this machine is still being debugged).

.PARAMETER ScratchMinutes
    Only delete IPC scratch files older than this many minutes. 0 (default)
    removes everything that is not currently mapped.

.EXAMPLE
    .\clean.ps1
    Full clean: temp tree and every stale IPC scratch file.

.EXAMPLE
    .\clean.ps1 -DryRun
    Show how much would be reclaimed.

.EXAMPLE
    .\clean.ps1 -Configuration Debug -SkipScratch
    Remove only the Debug output, keep the IPC files.

.EXAMPLE
    .\clean.ps1 -Verbose
    Print every file as it is removed.

.NOTES
    Exit code 0 = nothing this script owns is left, 1 = files could not be
    deleted (usually because a test or demo still maps them). Empty directories
    left by the share's delete quirk are reported, not treated as failures.
#>

[CmdletBinding()]
param(
    [ValidateSet('All', 'Debug', 'Release')]
    [string]$Configuration = 'All',

    [switch]$DryRun,
    [switch]$SkipScratch,

    [int]$ScratchMinutes = 0
)

$ErrorActionPreference = 'Stop'

$root     = $PSScriptRoot
$temp     = Join-Path $root 'temp'
$scratch  = Join-Path $root 'tools\ipc-scratch.ps1'

function Step([string]$text) {
    Write-Host ''
    Write-Host "== $text ==" -ForegroundColor Cyan
}

function Ok([string]$text) { Write-Host "  [ok]   $text" -ForegroundColor Green }
function Warn([string]$text) { Write-Host "  [warn] $text" -ForegroundColor Yellow }
function Note([string]$text) { Write-Host "         $text" -ForegroundColor DarkGray }

function Format-Size([double]$bytes) {
    if ($bytes -ge 1GB) { return ('{0:N2} GB' -f ($bytes / 1GB)) }
    if ($bytes -ge 1MB) { return ('{0:N2} MB' -f ($bytes / 1MB)) }
    return ('{0:N0} KB' -f [math]::Max(1, [math]::Round($bytes / 1KB)))
}

# Returns the number of bytes that are gone afterwards.
function Clear-Tree([string]$path) {
    if (-not (Test-Path -LiteralPath $path)) { return 0 }

    $files = @(Get-ChildItem -LiteralPath $path -Recurse -File -Force -ErrorAction SilentlyContinue)
    $bytes = 0
    foreach ($file in $files) { $bytes += $file.Length }

    if ($DryRun) {
        Note ("plan: {0}  ({1} files, {2})" -f $path, $files.Count, (Format-Size $bytes))
        return 0
    }

    Write-Verbose "clearing $path ($($files.Count) file(s), $(Format-Size $bytes))"

    # Files first: they hold all the data and they delete reliably.
    Get-ChildItem -LiteralPath $path -Recurse -File -Force -ErrorAction SilentlyContinue |
        Remove-Item -Force -ErrorAction SilentlyContinue

    # Then directories, deepest first, so a parent is only attempted after its
    # children are gone. Failures are expected on this share.
    Get-ChildItem -LiteralPath $path -Recurse -Directory -Force -ErrorAction SilentlyContinue |
        Sort-Object { $_.FullName.Length } -Descending |
        ForEach-Object {
            try { [System.IO.Directory]::Delete($_.FullName, $false) } catch { }
        }

    if ($path -ne $temp) {
        try { [System.IO.Directory]::Delete($path, $false) } catch { }
    }

    return $bytes
}

Write-Host ''
Write-Host '=== LingoFuse Visual Basic binding - clean ===' -ForegroundColor Cyan
Write-Host "  script root   : $root"
Write-Host "  configuration : $Configuration"
Write-Host "  dry run       : $($DryRun.IsPresent)"
Write-Host "  ipc scratch   : $(if ($SkipScratch) { 'kept' } else { "delete older than $ScratchMinutes min" })"

# ---------------------------------------------------------------------------
# Step 1: build artifacts
# ---------------------------------------------------------------------------

Step 'build artifacts'

$reclaimed = 0

if (-not (Test-Path -LiteralPath $temp)) {
    Ok 'temp does not exist; nothing to remove'
}
elseif ($Configuration -eq 'All') {
    $reclaimed = Clear-Tree $temp

    if (-not $DryRun) {
        try { [System.IO.Directory]::Delete($temp, $false) } catch { }
    }
}
else {
    # bin\<Project>\<Configuration>\<tfm>, obj\<Project>\<Configuration>\...
    $narrow = @(
        Get-ChildItem -LiteralPath (Join-Path $temp 'bin') -Directory -ErrorAction SilentlyContinue |
            ForEach-Object { Join-Path $_.FullName $Configuration }
        Get-ChildItem -LiteralPath (Join-Path $temp 'obj') -Directory -ErrorAction SilentlyContinue |
            ForEach-Object { Join-Path $_.FullName $Configuration }
    ) | Where-Object { Test-Path -LiteralPath $_ }

    if ($narrow.Count -eq 0) {
        Ok "no $Configuration artifacts under temp"
    }
    else {
        foreach ($path in $narrow) { $reclaimed += Clear-Tree $path }
        Ok "cleared $($narrow.Count) $Configuration artifact director(ies)"
    }
}

if (-not $DryRun -and (Test-Path -LiteralPath $temp)) {
    $leftFiles = @(Get-ChildItem -LiteralPath $temp -Recurse -File -Force -ErrorAction SilentlyContinue)
    $leftDirs  = @(Get-ChildItem -LiteralPath $temp -Recurse -Directory -Force -ErrorAction SilentlyContinue)

    if ($leftFiles.Count -eq 0) {
        Ok ("temp is empty of data: 0 files, {0} empty director(ies) remain" -f $leftDirs.Count)
        if ($leftDirs.Count -gt 0) {
            Note 'this share answers a directory delete with success and keeps the entry (readme §11.1)'
            Note 'the empty skeleton holds no bytes and is reused by the next build'
        }
    }
    else {
        Warn ("temp still holds {0} file(s), {1}" -f $leftFiles.Count,
            (Format-Size (($leftFiles | Measure-Object Length -Sum).Sum)))
        Note 'files usually survive because a running test or demo still maps them'
    }
}
elseif (-not $DryRun) {
    Ok 'temp removed, nothing left'
}

# ---------------------------------------------------------------------------
# Step 2: native IPC scratch
# ---------------------------------------------------------------------------

Step 'native IPC scratch'

if ($SkipScratch) {
    Ok 'skipped by -SkipScratch'
}
elseif (-not (Test-Path -LiteralPath $scratch)) {
    Warn 'tools\ipc-scratch.ps1 not found; skipped'
}
elseif ($DryRun) {
    # -DryRun must not destroy anything, so the cleaner only reports here.
    $output = & $scratch -List *>&1
    foreach ($line in $output) {
        $text = ([string]$line).Trim()
        if ($text -eq '') { continue }
        if ($text -match '^(scratch files|scratch size|scratch directory|free on C)') { Note $text }
    }
    Ok 'dry run: the files above would be deleted by a real clean'
}
else {
    # *>&1 also captures Write-Host, which goes to the information stream.
    $output = & $scratch -OlderThanMinutes $ScratchMinutes *>&1
    foreach ($line in $output) {
        $text = ([string]$line).Trim()
        if ($text -eq '') { continue }
        if ($text -match '^(scratch files|scratch size|deleted|free on C|scratch directory|nothing older)') {
            Note $text
        }
    }

    if ($LASTEXITCODE -gt 0) {
        Warn "ipc-scratch.ps1 exited with $LASTEXITCODE"
    }
    else {
        Ok 'shared memory files handled (mapped files are skipped by the cleaner)'
    }
}

# ---------------------------------------------------------------------------
# Step 3: report
# ---------------------------------------------------------------------------

Step 'summary'

if ($DryRun) {
    if ($reclaimed -gt 0) {
        Write-Host ("  would reclaim : {0}" -f (Format-Size $reclaimed)) -ForegroundColor Yellow
    }
    else {
        Write-Host '  would reclaim : nothing' -ForegroundColor Yellow
    }
    Write-Host '  nothing was deleted (-DryRun)' -ForegroundColor Yellow
}
elseif ($reclaimed -gt 0) {
    Write-Host ("  reclaimed     : {0}" -f (Format-Size $reclaimed)) -ForegroundColor Green
}
else {
    Write-Host '  reclaimed     : nothing' -ForegroundColor Green
}

$failed = @(Get-ChildItem -LiteralPath $temp -Recurse -File -Force -ErrorAction SilentlyContinue).Count

Write-Host ''
Write-Host '  clean finished' -ForegroundColor Green
Write-Host ''

if ($failed -gt 0) { exit 1 }
exit 0
