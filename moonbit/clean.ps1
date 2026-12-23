# =============================================================================
# clean.ps1 -- remove MoonBit binding build artefacts and stop demo processes.
#
# Removes <temp>\lf\moonbit and any lingering demo executables. The repository
# itself is never modified.
# =============================================================================
. (Join-Path $PSScriptRoot '_lf_env.ps1')

Write-LfHeader 'LingoFuse / MoonBit binding -- clean'
Stop-LfDemoProcesses
if (Test-Path -LiteralPath $LfTempRoot) {
    Remove-Item -LiteralPath $LfTempRoot -Recurse -Force -ErrorAction SilentlyContinue
    if (Test-Path -LiteralPath $LfTempRoot) { Write-LfWarn "$LfTempRoot still present (locked file?)" }
    else { Write-LfOk "removed $LfTempRoot" }
} else {
    Write-LfInfo "$LfTempRoot already clean"
}
exit 0