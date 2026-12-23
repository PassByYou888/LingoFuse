# =============================================================================
# build.ps1 -- compiles the Scala 3 LingoFuse binding and its unit test into
#              D:\Temp\lf\scala\build\classes.
# =============================================================================
param([string]$ScalaHome, [string]$JnaJar, [string]$GccPath, [string]$RuntimeDir)
. (Join-Path $PSScriptRoot '_lf_env.ps1')
Write-LfHeader 'LingoFuse Scala binding -- build'
Initialize-LfTempDirs
if ($ScalaHome) { $script:LfScalaHome = $ScalaHome }
if ($JnaJar) { $script:LfJnaJar = $JnaJar }
$java = Resolve-LfJava
$gcc = if ($GccPath) { $GccPath } else { Resolve-LfGcc }
$rt = Resolve-LfRuntimeDir $RuntimeDir
if (-not $java) { Write-LfFail 'java.exe not found'; exit 1 }
if (-not $gcc) { Write-LfFail 'gcc.exe not found'; exit 1 }
if (-not $rt) { Write-LfFail 'LingoFuse64.dll runtime directory not found'; exit 1 }
if (-not (Test-Path -LiteralPath $LfJnaJar)) { Write-LfFail "JNA jar not found: $LfJnaJar"; exit 1 }
if (-not (Test-Path -LiteralPath $LfScalaHome)) { Write-LfFail "Scala 3 distribution not found: $LfScalaHome"; exit 1 }
Write-LfInfo "scala  : $LfScalaHome"
Write-LfInfo "runtime: $rt"
if ((Build-LfBridgeDll $gcc) -ne 0) { Write-LfFail 'lf_bridge.dll build failed'; exit 1 }
Copy-LfRuntime $rt
Copy-Item -LiteralPath $LfJnaJar -Destination $LfBuildDir -Force
$jnaLocal = Join-Path $LfBuildDir 'jna-5.17.0.jar'
$cp = Get-LfScalaClasspath $jnaLocal
Set-Content -LiteralPath (Join-Path $LfBuildDir 'cp.txt') -Value $cp -Encoding ASCII
$classes = Join-Path $LfBuildDir 'classes'
$log = Join-Path $LfLogDir 'scalac.build.log'
$srcs = @((Join-Path $LfRoot 'lingofuse\LingoFuse.scala'), (Join-Path $LfRoot 'tests\TestUnit.scala'))
$output = & $java '-cp' $cp 'dotty.tools.dotc.Main' '-classpath' $cp '-d' $classes @srcs 2>&1
$code = $LASTEXITCODE
if ($output) { $output | Set-Content -LiteralPath $log -Encoding UTF8 }
if ($code -ne 0) { Write-LfFail "scalac failed ($code)"; $output | Select-Object -First 20 | ForEach-Object { Write-Host $_ }; exit 1 }
Write-LfOk "built classes in $classes"
exit 0