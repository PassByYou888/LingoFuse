<#
.SYNOPSIS
    Builds the LingoFuse Visual Basic (.NET) binding: the library, the test
    harness and the three cross-language demos.

.DESCRIPTION
    Follows the same shape as the other bindings in this repository: one plain
    PowerShell script per verb (build / clean / test), no solution file, no
    NuGet packages, and every artifact confined to one tree.

    VisualBasic\Directory.Build.props redirects obj\ and bin\ into
    VisualBasic\temp, so nothing is ever written next to the sources and
    clean.ps1 can reset the build with a single sweep.

    Steps:

      1  toolchain   dotnet SDK present, version and runtime printed
      2  restore     dotnet restore per project (skipped with -NoRestore)
      3  build       library -> test harness -> demos, each timed
      4  summary     artifact root, native library, temp\build-info.txt

    The native runtime is NOT copied: the binding's resolver walks up from the
    executable and finds lingofuse\Binary\LingoFuse64.dll from inside temp\bin.
    A missing native file is reported as a warning here and fails at run time.

.PARAMETER Configuration
    Build configuration. Debug (default) or Release.

.PARAMETER NoDemos
    Build only the library and the test harness.

.PARAMETER NoRestore
    Skip the explicit restore step (useful when a previous restore is warm).

.PARAMETER Clean
    Run clean.ps1 before building.

.PARAMETER Verbose
    Forward detailed MSBuild output instead of the minimal summary.

.EXAMPLE
    .\build.ps1
    Debug build of all five projects.

.EXAMPLE
    .\build.ps1 -Configuration Release -Clean
    Clean, then build Release.

.EXAMPLE
    .\build.ps1 -NoDemos -NoRestore
    Library and tests only.

.NOTES
    Exit code 0 = every project compiled, 1 = failure (the failing project is
    named in the transcript). PowerShell variable names are case insensitive,
    so the loop variable is $project and never $configuration.
#>

[CmdletBinding()]
param(
    [ValidateSet('Debug', 'Release')]
    [string]$Configuration = 'Debug',

    [switch]$NoDemos,
    [switch]$NoRestore,
    [switch]$Clean
)

$ErrorActionPreference = 'Stop'

$root     = $PSScriptRoot
$tempRoot = Join-Path $root 'temp'
$binRoot  = Join-Path $tempRoot 'bin'
$nativeDll = Join-Path (Split-Path $root -Parent) 'Binary\LingoFuse64.dll'

# ---------------------------------------------------------------------------
# Output helpers (same vocabulary as the other bindings)
# ---------------------------------------------------------------------------

function Step([string]$text) {
    Write-Host ''
    Write-Host "== $text ==" -ForegroundColor Cyan
}

function Ok([string]$text) { Write-Host "  [ok]   $text" -ForegroundColor Green }
function Warn([string]$text) { Write-Host "  [warn] $text" -ForegroundColor Yellow }
function Bad([string]$text) { Write-Host "  [fail] $text" -ForegroundColor Red }
function Note([string]$text) { Write-Host "         $text" -ForegroundColor DarkGray }

function Fail([string]$text) {
    Bad $text
    exit 1
}

# ---------------------------------------------------------------------------
# Project list
# ---------------------------------------------------------------------------
#
# Order matters: the test harness and the demos reference the library project,
# so building it first keeps a broken library from producing five identical
# cascades.

$projects = New-Object System.Collections.Generic.List[object]

$projects.Add([pscustomobject]@{
    Name = 'LingoFuse.VB'
    Path = 'src\LingoFuse.VB\LingoFuse.VB.vbproj'
    Kind = 'library'
})

$projects.Add([pscustomobject]@{
    Name = 'LingoFuse.VB.Tests'
    Path = 'test\LingoFuse.VB.Tests\LingoFuse.VB.Tests.vbproj'
    Kind = 'tests'
})

if (-not $NoDemos) {
    foreach ($demo in @('CrossService', 'CrossNode', 'CrossCall')) {
        $projects.Add([pscustomobject]@{
            Name = $demo
            Path = "demos\$demo\$demo.vbproj"
            Kind = 'demo'
        })
    }
}

Write-Host ''
Write-Host '=== LingoFuse Visual Basic binding - build ===' -ForegroundColor Cyan
Write-Host "  script root   : $root"
Write-Host "  configuration : $Configuration"
Write-Host "  artifact root : $binRoot"
Write-Host "  projects      : $($projects.Count)"

# ---------------------------------------------------------------------------
# Step 0: optional clean
# ---------------------------------------------------------------------------

if ($Clean) {
    Step 'clean'
    $cleanScript = Join-Path $root 'clean.ps1'
    if (-not (Test-Path -LiteralPath $cleanScript)) {
        Warn 'clean.ps1 not found; continuing without a clean'
    }
    else {
        & $cleanScript -Configuration $Configuration -SkipScratch
        if ($LASTEXITCODE -ne 0) {
            Fail "clean.ps1 failed (exit $LASTEXITCODE)"
        }
        Ok 'artifact tree reset'
    }
}

# ---------------------------------------------------------------------------
# Step 1: toolchain
# ---------------------------------------------------------------------------

Step 'toolchain'

$dotnet = Get-Command dotnet -ErrorAction SilentlyContinue
if ($null -eq $dotnet) {
    Bad 'the dotnet CLI was not found on PATH'
    Note 'install the .NET 9 SDK from https://dotnet.microsoft.com/'
    exit 1
}

$sdkVersion = (& dotnet --version) 2>$null
if ($LASTEXITCODE -ne 0) {
    Fail 'dotnet --version failed; the SDK installation looks broken'
}
Ok "dotnet SDK   : $sdkVersion ($($dotnet.Source))"

$runtimes = (& dotnet --list-runtimes) 2>$null
$runtimeLine = @($runtimes | Where-Object { $_ -match 'Microsoft\.NETCore\.App 9\.' } | Select-Object -First 1)
if ($runtimeLine.Count -gt 0) {
    Ok "net9 runtime : $runtimeLine"
}
else {
    Warn 'no Microsoft.NETCore.App 9.x runtime reported; the test executable may not start'
}

if (Test-Path -LiteralPath $nativeDll) {
    $size = [math]::Round((Get-Item -LiteralPath $nativeDll).Length / 1MB, 2)
    Ok "native       : $nativeDll ($size MB)"
}
else {
    Warn "native library not found: $nativeDll"
    Note 'the build succeeds, but every demo and network test needs it at run time'
}

# Missing project files are a configuration error, not a build failure.
foreach ($project in $projects) {
    if (-not (Test-Path -LiteralPath (Join-Path $root $project.Path))) {
        Fail "project file missing: $($project.Path)"
    }
}

# ---------------------------------------------------------------------------
# Step 2: restore
# ---------------------------------------------------------------------------

if ($NoRestore) {
    Step 'restore (skipped by -NoRestore)'
}
else {
    Step 'restore'

    foreach ($project in $projects) {
        $path = Join-Path $root $project.Path
        & dotnet restore $path --nologo -v quiet
        if ($LASTEXITCODE -ne 0) {
            Fail "restore failed: $($project.Name) (exit $LASTEXITCODE)"
        }
    }

    Ok "restored $($projects.Count) project(s) (SDK-style, no NuGet packages)"
}

# ---------------------------------------------------------------------------
# Step 3: build
# ---------------------------------------------------------------------------

Step "build ($Configuration)"

$msbuildVerbosity = if ($VerbosePreference -eq 'Continue') { 'detailed' } else { 'minimal' }
$logDir = Join-Path $tempRoot 'logs'
New-Item -ItemType Directory -Force -Path $logDir | Out-Null

$built = New-Object System.Collections.Generic.List[object]
$totalClock = [System.Diagnostics.Stopwatch]::StartNew()

foreach ($project in $projects) {
    $path = Join-Path $root $project.Path
    $buildLog = Join-Path $logDir ("build-{0}.log" -f $project.Name)
    $clock = [System.Diagnostics.Stopwatch]::StartNew()

    $buildArguments = @(
        'build', $path
        '--nologo'
        '-c', $Configuration
        '--no-restore'
        '-v', $msbuildVerbosity
        '-p:ContinuousIntegrationBuild=true'
    )

    # The transcript stays readable: MSBuild writes to its own log, and only a
    # failure or -Verbose brings the text back to the console. A demo that was
    # started by the interop matrix and is still shutting down keeps
    # LingoFuse.VB.dll locked; MSBuild reports that as MSB3021/MSB3027 after its
    # own ten one-second retries. One delayed attempt settles it, because the
    # process only needed a moment longer to release the image.
    $exitCode = 0
    for ($attempt = 1; $attempt -le 2; $attempt++) {
        if ($attempt -gt 1) {
            Warn ("$($project.Name) output is locked by a process that is still exiting, retrying in 3 s")
            Start-Sleep -Seconds 3
        }
        if ($VerbosePreference -eq 'Continue') {
            & dotnet @buildArguments *>&1 | Tee-Object -FilePath $buildLog | Out-Host
        }
        else {
            & dotnet @buildArguments *>&1 | Out-File -LiteralPath $buildLog -Encoding utf8
        }

        $exitCode = $LASTEXITCODE
        if ($exitCode -eq 0) { break }
        $locked = (Test-Path -LiteralPath $buildLog) -and
            ((Get-Content -LiteralPath $buildLog -Raw) -match 'MSB3021|MSB3027|being used by another process')
        if (-not $locked) { break }
    }

    $clock.Stop()

    if ($exitCode -ne 0) {
        Bad "$($project.Name) failed after $([math]::Round($clock.Elapsed.TotalSeconds, 1)) s (exit $exitCode)"
        Note "build log: $buildLog"
        if (Test-Path -LiteralPath $buildLog) {
            Get-Content -LiteralPath $buildLog -Tail 30 | ForEach-Object { Write-Host "    $_" -ForegroundColor DarkGray }
        }
        exit $exitCode
    }

    $outputRoot = Join-Path $binRoot $project.Name
    # The assembly name is not always the project name (the demos are
    # LingoFuse.VB.Demo.<Name>), so the output folder is taken from the newest
    # artifact the build produced, not from a name guess.
    $artifact = @(Get-ChildItem -LiteralPath $outputRoot -Recurse -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Extension -in '.dll', '.exe' } |
        Sort-Object LastWriteTime -Descending |
        Select-Object -First 1)

    $built.Add([pscustomobject]@{
        Name    = $project.Name
        Kind    = $project.Kind
        Ms      = [math]::Round($clock.Elapsed.TotalSeconds, 1)
        Output  = if ($artifact.Count -gt 0) { Split-Path -Parent $artifact[0].FullName } else { $outputRoot }
    })

    Ok ("{0,-22} {1,6:N1} s   {2}" -f $project.Name, $clock.Elapsed.TotalSeconds, $built[$built.Count - 1].Output)
}

$totalClock.Stop()
Ok ("total build time {0:N1} s" -f $totalClock.Elapsed.TotalSeconds)

# ---------------------------------------------------------------------------
# Step 4: summary and build info
# ---------------------------------------------------------------------------

Step 'summary'

New-Item -ItemType Directory -Force -Path $tempRoot | Out-Null
$infoPath = Join-Path $tempRoot 'build-info.txt'
$info = @(
    "built_at=$((Get-Date).ToString('yyyy-MM-dd HH:mm:ss'))"
    "dotnet=$($dotnet.Source)"
    "sdk=$sdkVersion"
    "configuration=$Configuration"
    "artifact_root=$binRoot"
    "native=$nativeDll"
    "projects=$($projects.Count)"
) + @($built | ForEach-Object { "output:$($_.Name)=$($_.Output)" })

Set-Content -LiteralPath $infoPath -Value $info -Encoding utf8
Ok "build info   : $infoPath"
Note 'clean.ps1 removes temp, including this file'

Write-Host ''
Write-Host '  build succeeded' -ForegroundColor Green
Write-Host ''
exit 0
