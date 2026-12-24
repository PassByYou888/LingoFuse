param(
  [string]$Koka = 'D:\Temp\lf\toolchains\koka\bin\koka.exe',
  [string]$SourceDir = "$PSScriptRoot\examples\SampleModel_abi",
  [string]$OutDir = "$PSScriptRoot\build"
)
$ErrorActionPreference = 'Stop'
if (-not (Test-Path -LiteralPath $Koka)) { throw "koka.exe not found: $Koka" }
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
Copy-Item "$PSScriptRoot\lingofuse\*" $OutDir -Force
Copy-Item "$SourceDir\*.kk" $OutDir -Force
Push-Location $OutDir
try {
  & $Koka --ccincdir=. --output=service_test samplemodelabiservicetest.kk
  if ($LASTEXITCODE -ne 0) { throw 'service_test compile failed' }
  & $Koka --ccincdir=. --output=call_test samplemodelabicalltest.kk
  if ($LASTEXITCODE -ne 0) { throw 'call_test compile failed' }
} finally { Pop-Location }
Write-Host "[OK] Koka ABI tests built under $OutDir"