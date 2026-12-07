# =============================================================================
# clean.ps1 -- remove every build artefact, cache and log.
#
# Responsibility: CLEAN ONLY. It never touches src\, examples\, tests\ or the
# repository's Binary\ directory. The only target is this binding's temp\ tree.
#
# The temp\ directory is the binding's single scratch area:
#   temp\build\     executables and the copied runtime DLLs
#   temp\nimcache\  Nim's C intermediate files (one dir per target)
#   temp\logs\      redirected stdout/stderr of the demo processes
#
# Usage:
#   .\clean.ps1            # empty temp\, keep the directory
#   .\clean.ps1 -RemoveDir # delete temp\ entirely
# =============================================================================
param(
    [switch]$RemoveDir
)

. (Join-Path $PSScriptRoot '_lf_env.ps1')

Write-LfHeader 'LingoFuse / Nim binding -- clean'

# A leftover demo process holds the IPC queue and its own exe file, which makes
# the delete below fail with a sharing violation. Stop them first.
Stop-LfProcesses
Write-LfInfo 'stopped any leftover demo processes'

if (-not (Test-Path -LiteralPath $LfTempDir)) {
    Write-LfOk 'temp\ does not exist, nothing to clean'
    exit 0
}

$before = 0
Get-ChildItem -LiteralPath $LfTempDir -Recurse -Force -ErrorAction SilentlyContinue |
    Where-Object { -not $_.PSIsContainer } |
    ForEach-Object { $before += $_.Length }

# Remove-Item -Recurse occasionally reports "directory is not empty" on deep
# trees (a Windows deletion-ordering quirk). Directory::Delete with a few
# retries is both faster and deterministic, so that is what is used here.
function Remove-LfTree {
    param([string]$Path)
    for ($i = 0; $i -lt 3; $i++) {
        try {
            if ([System.IO.Directory]::Exists($Path)) {
                [System.IO.Directory]::Delete($Path, $true)
            }
            return $true
        } catch {
            Start-Sleep -Milliseconds 300
        }
    }
    return (-not [System.IO.Directory]::Exists($Path))
}

$errors = 0
foreach ($child in @(Get-ChildItem -LiteralPath $LfTempDir -Force -ErrorAction SilentlyContinue)) {
    $ok = $true
    if ($child.PSIsContainer) {
        $ok = Remove-LfTree -Path $child.FullName
    } else {
        try { [System.IO.File]::Delete($child.FullName) } catch { $ok = $false }
    }
    if (-not $ok) {
        Write-LfWarn "could not remove $($child.Name)"
        $errors++
    }
}

if ($RemoveDir) {
    if (Remove-LfTree -Path $LfTempDir) {
        Write-LfOk 'temp\ removed entirely'
    } else {
        Write-LfWarn 'could not remove temp\ entirely'
        $errors++
    }
}

Write-LfInfo ("reclaimed {0:N1} MB" -f ($before / 1MB))

# Verification. A Windows directory that is still referenced by an open handle
# enters "delete pending": Directory.Delete succeeds, the files are gone, but
# the empty directory entry stays visible in listings until the handle closes
# (typically at process exit or reboot). That is not a failure of this script,
# so the hard criterion is "no files left"; lingering empty entries are only
# reported so nobody is surprised by what they see in Explorer.
if (Test-Path -LiteralPath $LfTempDir) {
    $leftFiles = @(Get-ChildItem -LiteralPath $LfTempDir -Recurse -Force -File -ErrorAction SilentlyContinue)
    $leftDirs = @(Get-ChildItem -LiteralPath $LfTempDir -Force -ErrorAction SilentlyContinue)
    if ($leftFiles.Count -gt 0) {
        Write-LfFail "$($leftFiles.Count) file(s) still present:"
        $leftFiles | Select-Object -First 10 | ForEach-Object { Write-Host "       $($_.FullName)" }
        exit 1
    }
    if ($leftDirs.Count -gt 0) {
        $names = ($leftDirs | ForEach-Object { $_.Name }) -join ', '
        Write-LfWarn "no files left, but $($leftDirs.Count) empty directory entries still visible: $names"
        Write-LfInfo 'these are delete-pending: the OS releases them once the owning handle closes (process exit / reboot)'
    } else {
        Write-LfOk 'temp\ is completely empty'
    }
}

if ($errors -gt 0) {
    Write-LfFail "$errors item(s) could not be removed"
    exit 1
}
exit 0
