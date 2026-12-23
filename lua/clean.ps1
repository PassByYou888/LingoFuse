# =============================================================================
# clean.ps1 -- removes build / temp / logs output of this binding.
# =============================================================================
param()
. (Join-Path $PSScriptRoot '_lf_env.ps1')
Write-LfHeader 'LingoFuse Lua / LuaJIT binding -- clean'
if (Test-Path -LiteralPath $LfTempRoot) {
    foreach ($d in @($LfBuildDir, $LfTmpDir, $LfLogDir)) {
        if (Test-Path -LiteralPath $d) { Remove-Item -LiteralPath $d -Recurse -Force -ErrorAction SilentlyContinue }
    }
    if ((Get-ChildItem -LiteralPath $LfTempRoot -Force | Measure-Object).Count -eq 0) {
        Remove-Item -LiteralPath $LfTempRoot -Force -ErrorAction SilentlyContinue
    }
}
Write-LfOk "cleaned $LfTempRoot"
exit 0