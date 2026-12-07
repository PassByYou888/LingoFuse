# build.ps1 - compiles the Kotlin binding and (optionally) its test suites.
#
# No Gradle, no Maven: one kotlinc invocation per module keeps the build
# inspectable and matches the rest of the repository, where every language
# binding ships a plain build script.
#
#   .\build.ps1                 # main module only
#   .\build.ps1 -WithTests      # main + test module (needed by test.ps1)
#   .\build.ps1 -Clean          # wipe the artifact root first
#
# Output layout under the artifact root (S:\lingofuse\kotlinc\temp by default):
#   bin\              native payload copied from ..\Binary
#   build\classes\    main module classes
#   build\test-classes\ test module classes
#   build\build-info.txt
#
# Exit code: 0 = compiled, 1 = failure.

[CmdletBinding()]
param(
    [string]$Kotlinc = '',
    [string]$TempRoot = '',
    [switch]$WithTests,
    [switch]$Clean
)

$ErrorActionPreference = 'Stop'
$scriptRoot = $PSScriptRoot
$repoRoot = Split-Path -Parent $scriptRoot
$binaryDir = Join-Path $repoRoot 'Binary'
$sourceRoot = Join-Path $scriptRoot 'src'

function Fail([string]$text) {
    Write-Host "  [fail] $text" -ForegroundColor Red
    exit 1
}

function Step([string]$text) {
    Write-Host ''
    Write-Host "== $text ==" -ForegroundColor Cyan
}

function Ok([string]$text) {
    Write-Host "  [ok]   $text" -ForegroundColor Green
}

# Remove-Item -Recurse is unreliable on SMB shares: it deletes a directory before
# the children are gone and then reports "directory is not empty". The .NET API
# walks the tree bottom-up and works on both local disks and network shares.
function Remove-Tree([string]$path) {
    if (-not (Test-Path -LiteralPath $path)) { return }
    try {
        [System.IO.Directory]::Delete($path, $true)
    } catch {
        try {
            Remove-Item -LiteralPath $path -Recurse -Force -ErrorAction Stop
        } catch {
            Write-Host "  [warn] could not remove $path : $($_.Exception.Message)" -ForegroundColor Yellow
        }
    }
    # Directory entries on an SMB share stay visible for a moment after deletion;
    # give the redirector time so the same name can be created again.
    Start-Sleep -Milliseconds 300
}

# ---------------------------------------------------------------- artifacts ---
if ([string]::IsNullOrWhiteSpace($TempRoot)) {
    if (-not [string]::IsNullOrWhiteSpace($env:LINGOFUSE_KOTLIN_TEMP)) {
        $TempRoot = $env:LINGOFUSE_KOTLIN_TEMP
    } elseif (Test-Path -LiteralPath 'S:\lingofuse\kotlinc') {
        $TempRoot = 'S:\lingofuse\kotlinc\temp'
    } else {
        $TempRoot = Join-Path $scriptRoot 'temp'
        Write-Host "  [warn] S: is not mounted, using '$TempRoot'" -ForegroundColor Yellow
    }
}

$binDir = Join-Path $TempRoot 'bin'
$buildDir = Join-Path $TempRoot 'build'
$mainClasses = Join-Path $buildDir 'classes'
$testClasses = Join-Path $buildDir 'test-classes'

if ($Clean -and (Test-Path -LiteralPath $TempRoot)) {
    Step 'clean'
    # Only remove what this script owns; temp\ may hold unrelated scratch data.
    foreach ($owned in @($binDir, $buildDir)) {
        Remove-Tree $owned
    }
    Ok 'removed bin\ and build\'
}

# ------------------------------------------------------------------- tools ---
Step 'toolchain'
if ([string]::IsNullOrWhiteSpace($Kotlinc)) {
    if (-not [string]::IsNullOrWhiteSpace($env:KOTLIN_HOME)) {
        $candidate = Join-Path $env:KOTLIN_HOME 'bin\kotlinc.bat'
        if (Test-Path -LiteralPath $candidate) { $Kotlinc = $candidate }
    }
}
if ([string]::IsNullOrWhiteSpace($Kotlinc)) {
    $cmd = Get-Command kotlinc.bat -ErrorAction SilentlyContinue
    if ($null -eq $cmd) { $cmd = Get-Command kotlinc -ErrorAction SilentlyContinue }
    if ($null -ne $cmd) { $Kotlinc = $cmd.Source }
}
if ([string]::IsNullOrWhiteSpace($Kotlinc) -or -not (Test-Path -LiteralPath $Kotlinc)) {
    Fail 'kotlinc not found: pass -Kotlinc, set KOTLIN_HOME, or add it to PATH'
}
$kotlinHome = Split-Path -Parent (Split-Path -Parent $Kotlinc)
$stdlib = Join-Path $kotlinHome 'lib\kotlin-stdlib.jar'
if (-not (Test-Path -LiteralPath $stdlib)) {
    Fail "kotlin-stdlib.jar missing next to $Kotlinc"
}
Ok "kotlinc: $Kotlinc"

# -------------------------------------------------------------- native libs ---
Step 'native payload'
New-Item -ItemType Directory -Force -Path $binDir | Out-Null
foreach ($name in @('LingoFuse64.dll', 'z_ipc_64.dll', 'mimalloc64.dll', 'mimalloc-redirect.dll')) {
    $source = Join-Path $binaryDir $name
    if (-not (Test-Path -LiteralPath $source)) {
        if ($name -eq 'mimalloc-redirect.dll') { continue }  # optional shim
        Fail "$name missing under $binaryDir"
    }
    Copy-Item -LiteralPath $source -Destination (Join-Path $binDir $name) -Force
}
Ok "copied into $binDir"

# ------------------------------------------------------------------- build ---
function Invoke-Kotlinc([string[]]$arguments, [string]$label) {
    & $Kotlinc @arguments
    if ($LASTEXITCODE -ne 0) {
        Fail "$label failed with exit code $LASTEXITCODE"
    }
}

Step 'main module'
$mainSources = @(Get-ChildItem -LiteralPath (Join-Path $sourceRoot 'main\kotlin') -Recurse -Filter *.kt |
    Sort-Object FullName | ForEach-Object { $_.FullName })
if ($mainSources.Count -eq 0) { Fail 'no main sources found' }
New-Item -ItemType Directory -Force -Path $mainClasses | Out-Null
# -jvm-target 21: the FFM API used here is final in JDK 22, but 21 bytecode runs
# on every JDK the binding supports, and kotlinc 2.x still caps the target at 21.
$mainArguments = @('-d', $mainClasses, '-jvm-target', '21') + $mainSources
Invoke-Kotlinc $mainArguments 'main module'
$mainCount = @(Get-ChildItem -LiteralPath $mainClasses -Recurse -Filter *.class).Count
Ok "$($mainSources.Count) sources -> $mainCount classes"

if ($WithTests) {
    Step 'test module'
    $testSources = @(Get-ChildItem -LiteralPath (Join-Path $sourceRoot 'test\kotlin') -Recurse -Filter *.kt |
        Sort-Object FullName | ForEach-Object { $_.FullName })
    if ($testSources.Count -eq 0) { Fail 'no test sources found' }
    Remove-Tree $testClasses
    New-Item -ItemType Directory -Force -Path $testClasses | Out-Null
    # -Xfriend-paths lets the tests reach `internal` members (AsyncTask.complete).
    # kotlinc warns that the value is an obsolete form without '='; the form with
    # '=' is what it wants, so keep it joined.
    $testArguments = @('-classpath', $mainClasses, "-Xfriend-paths=$mainClasses",
        '-d', $testClasses, '-jvm-target', '21') + $testSources
    Invoke-Kotlinc $testArguments 'test module'
    $testCount = @(Get-ChildItem -LiteralPath $testClasses -Recurse -Filter *.class).Count
    Ok "$($testSources.Count) sources -> $testCount classes"
}

# -------------------------------------------------------------- build info ---
$info = @(
    "built_at=$((Get-Date).ToString('yyyy-MM-dd HH:mm:ss'))",
    "kotlinc=$Kotlinc",
    "artifact_root=$TempRoot",
    "main_classes=$mainClasses",
    "test_classes=$testClasses",
    "with_tests=$($WithTests.IsPresent)"
)
$infoPath = Join-Path $buildDir 'build-info.txt'
Set-Content -LiteralPath $infoPath -Value $info -Encoding utf8
Ok "build info: $infoPath"

Write-Host ''
Write-Host '  build finished' -ForegroundColor Green
Write-Host ''
exit 0
