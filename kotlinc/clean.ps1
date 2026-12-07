# clean.ps1 - empties the artifact root.
#
# The project mandates that every build product, log and scratch file of the
# Kotlin binding lives under one root (S:\lingofuse\kotlinc\temp by default) and
# that no data is left there when the work is done. This script is what makes that
# promise checkable.
#
# Two platform facts drive the implementation:
#
#  1. Remove-Item -Recurse fails on this SMB share ("directory is not empty"):
#     it deletes a parent before the children are gone. Files are therefore
#     removed individually, leaf first.
#  2. S:\lingofuse\kotlinc\temp sits on \\hpc888\Demos, where a DIRECTORY cannot
#     be deleted at all: [System.IO.Directory]::Delete, `rd /s /q` and the UNC
#     path all report success while the entry stays visible (the ACL grants
#     Everyone FullControl, so this is server-side, not permissions). Directories
#     can only be renamed or moved. The hard acceptance criterion is therefore
#     "no files remain"; surviving empty directories are reported, not failed.
#
#   .\clean.ps1                 # remove every file under the artifact root
#   .\clean.ps1 -Keep bin       # keep the native payload copy (faster rebuilds)
#   .\clean.ps1 -WhatIf         # only list what would be removed
#
# Exit code: 0 = no files left (or -WhatIf), 1 = something is still there.

[CmdletBinding()]
param(
    [string]$TempRoot = '',
    [string[]]$Keep = @(),
    [switch]$WhatIf
)

$ErrorActionPreference = 'Stop'
$scriptRoot = $PSScriptRoot

function Step([string]$text) {
    Write-Host ''
    Write-Host "== $text ==" -ForegroundColor Cyan
}
function Ok([string]$text) { Write-Host "  [ok]   $text" -ForegroundColor Green }
function Warn([string]$text) { Write-Host "  [warn] $text" -ForegroundColor Yellow }
function Bad([string]$text) { Write-Host "  [fail] $text" -ForegroundColor Red }

function Resolve-TempRoot {
    if (-not [string]::IsNullOrWhiteSpace($TempRoot)) { return $TempRoot }
    if (-not [string]::IsNullOrWhiteSpace($env:LINGOFUSE_KOTLIN_TEMP)) { return $env:LINGOFUSE_KOTLIN_TEMP }
    if (Test-Path -LiteralPath 'S:\lingofuse\kotlinc') { return 'S:\lingofuse\kotlinc\temp' }
    return (Join-Path $scriptRoot 'temp')
}

# True when the path is one of the -Keep names or lives under one of them.
function Test-Kept([string]$fullPath, [string]$root) {
    if ($Keep.Count -eq 0) { return $false }
    $relative = $fullPath.Substring($root.Length).TrimStart('\')
    $first = $relative.Split('\')[0]
    return ($Keep -contains $first)
}

$root = Resolve-TempRoot

Step 'artifact root'
if (-not (Test-Path -LiteralPath $root)) {
    Ok "already absent: $root"
    Write-Host ''
    exit 0
}
Ok $root

# ---------------------------------------------------------------- files first ---
$files = @(Get-ChildItem -LiteralPath $root -Recurse -Force -File -ErrorAction SilentlyContinue |
    Where-Object { -not (Test-Kept $_.FullName $root) })
if ($files.Count -eq 0) {
    Ok 'no files to remove'
} else {
    Step "removing $($files.Count) file(s)"
    $fileFailures = New-Object System.Collections.Generic.List[string]
    foreach ($file in $files) {
        if ($WhatIf) {
            Write-Host "  would remove: $($file.FullName.Substring($root.Length).TrimStart('\'))"
            continue
        }
        try {
            Remove-Item -LiteralPath $file.FullName -Force -ErrorAction Stop
        } catch {
            $fileFailures.Add("$($file.FullName): $($_.Exception.Message)")
        }
    }
    if ($fileFailures.Count -eq 0) {
        if (-not $WhatIf) { Ok "removed $($files.Count) file(s)" }
    } else {
        foreach ($failure in $fileFailures) { Bad $failure }
    }
}

# ----------------------------------------------------------- then directories ---
$directories = @(Get-ChildItem -LiteralPath $root -Recurse -Force -Directory -ErrorAction SilentlyContinue |
    Where-Object { -not (Test-Kept $_.FullName $root) } |
    Sort-Object { $_.FullName.Length } -Descending)
$survivors = New-Object System.Collections.Generic.List[string]
foreach ($directory in $directories) {
    if ($WhatIf) { continue }
    try { [System.IO.Directory]::Delete($directory.FullName, $false) } catch { }
    Start-Sleep -Milliseconds 20
    if (Test-Path -LiteralPath $directory.FullName) {
        $survivors.Add($directory.FullName.Substring($root.Length).TrimStart('\'))
    }
}

# ------------------------------------------------------------------- verify ---
Step 'verify'
if ($WhatIf) {
    Write-Host '  dry run: nothing was deleted'
    Write-Host ''
    exit 0
}

$remainingFiles = @(Get-ChildItem -LiteralPath $root -Recurse -Force -File -ErrorAction SilentlyContinue)
if ($remainingFiles.Count -eq 0) {
    Ok 'artifact root contains no files'
} else {
    foreach ($file in $remainingFiles) { Bad "still present: $($file.FullName)" }
    Write-Host ''
    exit 1
}

if ($survivors.Count -gt 0) {
    Warn "$($survivors.Count) empty director$(if ($survivors.Count -eq 1) { 'y' } else { 'ies' }) could not be deleted (SMB share: directories can only be renamed or moved)"
    foreach ($survivor in $survivors) { Write-Host "         empty: $survivor" -ForegroundColor DarkGray }
}
Write-Host ''
exit 0
