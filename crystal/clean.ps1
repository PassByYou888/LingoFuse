# clean.ps1 -- removes build / temp / logs output of this binding.
. (Join-Path $PSScriptRoot '_lf_env.ps1')
Write-LfHeader 'LingoFuse Crystal binding -- clean'
if (Test-Path -LiteralPath $LfTempRoot) { Remove-Item -LiteralPath $LfTempRoot -Recurse -Force -ErrorAction SilentlyContinue }
Write-LfOk "cleaned $LfTempRoot"
exit 0