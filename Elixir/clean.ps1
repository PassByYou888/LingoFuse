#Requires -Version 5.1
<#
.SYNOPSIS
    Remove build artefacts from the LingoFuse Elixir binding.

.DESCRIPTION
    Three cumulative levels, mirroring the other LingoFuse bindings:

      Default:  temp/** files             (NIF objects, compiler log, interop
                                           exchange files, Pascal output)
                _build/** files          (Elixir compile output)
                stray *.obj / *.o / *.lib in the binding root and c_src/

      -Deep:    everything from the default level, plus
                nif/lingofuse_nif.{dll,so,dylib}

      -All:     everything from -Deep, plus the _build/ and temp/ directory
                trees themselves

    The compiled NIF under nif/ survives a default clean on purpose: it is the
    binding's artefact, and removing it forces a C rebuild on the next test run.

    Idempotent: running it twice is not an error; missing paths are reported as
    "skip". Directory removal is best effort - the source tree may live on an
    SMB volume that refuses directory deletion, in which case the files are
    removed, the empty directories stay, and the script says so instead of
    failing.

.PARAMETER Deep
    Also remove the compiled NIF under nif/.

.PARAMETER All
    Also remove the _build/ and temp/ directory trees (implies -Deep).

.PARAMETER DryRun
    Print what would be removed without deleting anything.

.EXAMPLE
    .\clean.ps1
    Default clean: intermediates only, NIF kept.

.EXAMPLE
    .\clean.ps1 -Deep -DryRun
    Preview a clean that would also drop the NIF.

.EXAMPLE
    .\clean.ps1 -All
    Full clean: everything except sources, docs and scripts.
#>

[CmdletBinding()]
param(
    [switch]$Deep,
    [switch]$All,
    [switch]$DryRun
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$global:LASTEXITCODE = 0

if ($All) {
    $Deep = $true
}

# --- Paths -----------------------------------------------------------------

$ScriptDir = $PSScriptRoot

if (-not (Test-Path -Path (Join-Path $ScriptDir 'mix.exs') -PathType Leaf)) {
    Write-Host '[FATAL] mix.exs not found; clean.ps1 must sit in the binding root' -ForegroundColor Red
    Write-Host '        Refusing to delete anything outside a binding directory.' -ForegroundColor Yellow
    exit 1
}

$TempDir = Join-Path $ScriptDir 'temp'
$BuildDir = Join-Path $ScriptDir '_build'
$NifDir = Join-Path $ScriptDir 'nif'

# --- Counters --------------------------------------------------------------

$script:RemovedFiles = 0
$script:RemovedDirs = 0
$script:KeptDirs = 0

# --- Helpers ---------------------------------------------------------------

function Write-Head {
    param([Parameter(Mandatory = $true)][string]$Label)
    Write-Host ''
    Write-Host "==> $Label" -ForegroundColor Cyan
}

function Remove-FileItem {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Label
    )
    if ($DryRun) {
        Write-Host "    would remove: $Label" -ForegroundColor Yellow
        return
    }
    try {
        Remove-Item -LiteralPath $Path -Force -ErrorAction Stop
        $script:RemovedFiles++
        Write-Host "    removed: $Label" -ForegroundColor Green
    } catch {
        Write-Host "    failed: $Label ($($_.Exception.Message))" -ForegroundColor Red
    }
}

function Remove-TreeContents {
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [Parameter(Mandatory = $true)][string]$Label
    )
    if (-not (Test-Path -Path $Root)) {
        Write-Host "    skip (not found): $Label" -ForegroundColor DarkGray
        return
    }
    # @() matters: a single match comes back as one FileInfo, and under
    # Set-StrictMode that object has no .Count property.
    $files = @(Get-ChildItem -Path $Root -Recurse -File -Force -ErrorAction SilentlyContinue)
    if ($files.Count -eq 0) {
        Write-Host "    skip (already empty): $Label" -ForegroundColor DarkGray
        return
    }
    foreach ($file in $files) {
        $rel = $file.FullName.Substring($ScriptDir.Length + 1)
        Remove-FileItem -Path $file.FullName -Label $rel
    }
}

function Remove-TreeBestEffort {
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [Parameter(Mandatory = $true)][string]$Label
    )
    if (-not (Test-Path -Path $Root)) {
        Write-Host "    skip (not found): $Label" -ForegroundColor DarkGray
        return
    }
    if ($DryRun) {
        Write-Host "    would remove tree: $Label" -ForegroundColor Yellow
        return
    }

    # Files first: a recursive delete can abort half way on SMB volumes, which
    # would otherwise leave the tree in an unknown state.
    Remove-TreeContents -Root $Root -Label $Label

    $dirs = Get-ChildItem -Path $Root -Recurse -Directory -Force -ErrorAction SilentlyContinue |
        Sort-Object { $_.FullName.Length } -Descending
    foreach ($dir in $dirs) {
        try {
            Remove-Item -LiteralPath $dir.FullName -Force -ErrorAction Stop
            $script:RemovedDirs++
        } catch {
            $script:KeptDirs++
        }
    }
    try {
        Remove-Item -LiteralPath $Root -Force -ErrorAction Stop
        $script:RemovedDirs++
        Write-Host "    removed tree: $Label" -ForegroundColor Green
    } catch {
        if (Test-Path -Path $Root) {
            Write-Host "    emptied but could not delete directory: $Label" -ForegroundColor Yellow
            Write-Host '             (this volume refuses directory removal; files are gone)' -ForegroundColor DarkGray
        } else {
            Write-Host "    removed tree: $Label" -ForegroundColor Green
        }
    }
}

function Remove-FilesByPattern {
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [Parameter(Mandatory = $true)][string]$Filter
    )
    $rootLabel = '.'
    if ($Root -ne $ScriptDir) {
        $rootLabel = $Root.Substring($ScriptDir.Length + 1)
    }
    if (-not (Test-Path -Path $Root)) {
        Write-Host ("    skip (no dir): {0}" -f $rootLabel) -ForegroundColor DarkGray
        return
    }
    $items = @(Get-ChildItem -Path $Root -Filter $Filter -File -Force -ErrorAction SilentlyContinue)
    if ($items.Count -eq 0) {
        Write-Host ("    skip (no matches): {0}/{1}" -f $rootLabel, $Filter) -ForegroundColor DarkGray
        return
    }
    foreach ($item in $items) {
        Remove-FileItem -Path $item.FullName -Label $item.FullName.Substring($ScriptDir.Length + 1)
    }
}

Write-Host ''
Write-Host '====================================================================' -ForegroundColor Magenta
Write-Host '  LingoFuse Elixir binding - clean' -ForegroundColor Magenta
Write-Host '====================================================================' -ForegroundColor Magenta
if ($DryRun) {
    Write-Host '  mode: dry run (nothing will be deleted)' -ForegroundColor Yellow
}

# --- Step 1: temp ----------------------------------------------------------

Write-Head 'temp/ (NIF objects, compiler log, interop exchange)'
Remove-TreeContents -Root $TempDir -Label 'temp/'

# --- Step 2: _build --------------------------------------------------------

Write-Head '_build/ (Elixir compile output)'
Remove-TreeContents -Root $BuildDir -Label '_build/'

# --- Step 3: stray objects -------------------------------------------------

Write-Head 'stray object files'
foreach ($pattern in @('*.obj', '*.o', '*.lib')) {
    Remove-FilesByPattern -Root $ScriptDir -Filter $pattern
    $srcDir = Join-Path $ScriptDir 'c_src'
    if (Test-Path -Path $srcDir) {
        Remove-FilesByPattern -Root $srcDir -Filter $pattern
    }
}

# --- Step 4: deep clean ----------------------------------------------------

if ($Deep) {
    Write-Head 'deep clean (compiled NIF)'
    foreach ($name in @('lingofuse_nif.dll', 'lingofuse_nif.so', 'lingofuse_nif.dylib')) {
        Remove-FilesByPattern -Root $NifDir -Filter $name
    }
}

# --- Step 5: full clean ----------------------------------------------------

if ($All) {
    Write-Head 'full clean (directory trees)'
    Remove-TreeBestEffort -Root $BuildDir -Label '_build/'
    Remove-TreeBestEffort -Root $TempDir -Label 'temp/'
}

# --- Summary ---------------------------------------------------------------

Write-Host ''
if ($DryRun) {
    Write-Host 'Dry run completed. No files were deleted.' -ForegroundColor Yellow
} else {
    Write-Host ("Clean completed: {0} file(s) removed, {1} director(ies) removed." -f $script:RemovedFiles, $script:RemovedDirs) -ForegroundColor Green
    if ($script:KeptDirs -gt 0) {
        Write-Host ("Note: {0} empty director(ies) could not be deleted on this volume (SMB)." -f $script:KeptDirs) -ForegroundColor Yellow
    }
}
Write-Host ''

exit 0
