# =============================================================================
# clean.ps1 -- remove every build artefact produced by the V binding.
#
# Only touches <temp>\lf\v (the binding's scratch root). Never modifies the
# repository sources or the shared Binary\ directory.
# =============================================================================
param([switch]$RemoveRoot)

. (Join-Path $PSScriptRoot '_lf_env.ps1')

Write-LfHeader 'LingoFuse / V binding -- clean'
Stop-LfDemoProcesses

if (-not (Test-Path -LiteralPath $LfTempRoot)) {
    Write-LfOk "$LfTempRoot does not exist, nothing to clean"
    exit 0
}

if ($RemoveRoot) {
    Remove-Item -LiteralPath $LfTempRoot -Recurse -Force -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $LfTempRoot) { Write-LfWarn 'could not remove the temp root entirely' } else { Write-LfOk "$LfTempRoot removed" }
} else {
    foreach ($child in @(Get-ChildItem -LiteralPath $LfTempRoot -Force -ErrorAction SilentlyContinue)) {
        try { Remove-Item -LiteralPath $child.FullName -Recurse -Force -ErrorAction SilentlyContinue } catch {}
    }
    $left = @(Get-ChildItem -LiteralPath $LfTempRoot -Recurse -Force -File -ErrorAction SilentlyContinue)
    if ($left.Count -eq 0) { Write-LfOk "$LfTempRoot emptied" } else { Write-LfWarn "$($left.Count) file(s) could not be removed"; exit 1 }
}
exit 0