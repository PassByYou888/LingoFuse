# check_env.ps1 - verifies the toolchain the Kotlin binding needs.
#
# Everything is resolved relative to this script so the directory can be copied
# anywhere. The only exception is the artifact root: the project mandates that
# build output and scratch data live on S:\lingofuse\kotlinc\temp, so that path
# is the default and it degrades gracefully when S: is not mounted.
#
# Exit code: 0 = ready, 1 = at least one hard requirement is missing.

[CmdletBinding()]
param(
    # Path to kotlinc.bat. Defaults to KOTLIN_HOME\bin\kotlinc.bat, then PATH.
    [string]$Kotlinc = '',
    # Overrides the artifact root. Defaults to $env:LINGOFUSE_KOTLIN_TEMP,
    # then S:\lingofuse\kotlinc\temp, then <script>\temp.
    [string]$TempRoot = ''
)

$ErrorActionPreference = 'Stop'
$scriptRoot = $PSScriptRoot
$repoRoot = Split-Path -Parent $scriptRoot
$binaryDir = Join-Path $repoRoot 'Binary'

$failures = New-Object System.Collections.Generic.List[string]
$warnings = New-Object System.Collections.Generic.List[string]

function Write-Section([string]$text) {
    Write-Host ''
    Write-Host "== $text ==" -ForegroundColor Cyan
}

function Write-Ok([string]$text) { Write-Host "  [ok]   $text" -ForegroundColor Green }
function Write-Warn([string]$text) { Write-Host "  [warn] $text" -ForegroundColor Yellow }
function Write-Fail([string]$text) { Write-Host "  [fail] $text" -ForegroundColor Red }

# ---------------------------------------------------------------- artifacts ---
Write-Section 'artifact root'
if ([string]::IsNullOrWhiteSpace($TempRoot)) {
    if (-not [string]::IsNullOrWhiteSpace($env:LINGOFUSE_KOTLIN_TEMP)) {
        $TempRoot = $env:LINGOFUSE_KOTLIN_TEMP
    } elseif (Test-Path -LiteralPath 'S:\lingofuse\kotlinc') {
        $TempRoot = 'S:\lingofuse\kotlinc\temp'
    } else {
        $TempRoot = Join-Path $scriptRoot 'temp'
        $warnings.Add("S: is not mounted, falling back to '$TempRoot'")
    }
}
try {
    New-Item -ItemType Directory -Force -Path $TempRoot | Out-Null
    $probe = Join-Path $TempRoot ('.env-probe-' + [Guid]::NewGuid().ToString('N'))
    Set-Content -LiteralPath $probe -Value 'ok' -Encoding ascii
    Remove-Item -LiteralPath $probe -Force
    Write-Ok "writable: $TempRoot"
} catch {
    Write-Fail "not writable: $TempRoot ($($_.Exception.Message))"
    $failures.Add('artifact root not writable')
}

# --------------------------------------------------------------------- java ---
Write-Section 'java'
$javaExe = $null
if (-not [string]::IsNullOrWhiteSpace($env:JAVA_HOME)) {
    $candidate = Join-Path $env:JAVA_HOME 'bin\java.exe'
    if (Test-Path -LiteralPath $candidate) { $javaExe = $candidate }
}
if ($null -eq $javaExe) {
    $cmd = Get-Command java -ErrorAction SilentlyContinue
    if ($null -ne $cmd) { $javaExe = $cmd.Source }
}
if ($null -eq $javaExe) {
    Write-Fail 'java not found (set JAVA_HOME or add it to PATH)'
    $failures.Add('java missing')
} else {
    # java -version writes to stderr on every JDK, so merge the streams.
    $versionText = (& $javaExe -version 2>&1 | Out-String)
    $match = [regex]::Match($versionText, '"(\d+)(\.(\d+))?')
    if (-not $match.Success) {
        Write-Fail "cannot parse the java version: $versionText"
        $failures.Add('java version unreadable')
    } else {
        $major = [int]$match.Groups[1].Value
        if ($major -lt 22) {
            Write-Fail "java $major is too old: the binding uses the final FFM API (JDK 22+)"
            $failures.Add('java too old')
        } else {
            Write-Ok "java $major at $javaExe"
        }
    }
    # --enable-native-access must be accepted, otherwise every downcall fails.
    $nativeProbe = (& $javaExe '--enable-native-access=ALL-UNNAMED' -version 2>&1 | Out-String)
    if ($nativeProbe -match 'Unrecognized|Unrecognised|not recognized') {
        Write-Fail 'this JVM rejects --enable-native-access=ALL-UNNAMED'
        $failures.Add('native access flag rejected')
    } else {
        Write-Ok 'accepts --enable-native-access=ALL-UNNAMED'
    }
}

# ------------------------------------------------------------------ kotlinc ---
Write-Section 'kotlinc'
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
    Write-Fail 'kotlinc not found (pass -Kotlinc, or set KOTLIN_HOME, or add it to PATH)'
    $failures.Add('kotlinc missing')
} else {
    $kotlinHome = Split-Path -Parent (Split-Path -Parent $Kotlinc)
    $stdlib = Join-Path $kotlinHome 'lib\kotlin-stdlib.jar'
    if (Test-Path -LiteralPath $stdlib) {
        Write-Ok "kotlinc at $Kotlinc"
        Write-Ok "stdlib at $stdlib"
    } else {
        Write-Fail "kotlin-stdlib.jar missing next to $Kotlinc"
        $failures.Add('kotlin stdlib missing')
    }
}

# ------------------------------------------------------------------ payload ---
Write-Section 'native payload'
$required = @('LingoFuse64.dll', 'z_ipc_64.dll', 'mimalloc64.dll', 'mimalloc-redirect.dll')
foreach ($name in $required) {
    $path = Join-Path $binaryDir $name
    if (Test-Path -LiteralPath $path) {
        Write-Ok "$name"
    } elseif ($name -eq 'mimalloc-redirect.dll') {
        # Optional: only the mimalloc shim needs it, the binding does not.
        Write-Warn "$name missing (optional)"
    } else {
        Write-Fail "$name missing under $binaryDir"
        $failures.Add("missing $name")
    }
}

# The cross-process demos need a relay; without it only single-process runs work.
$relay = Join-Path $binaryDir 'CrossService.exe'
if (Test-Path -LiteralPath $relay) {
    Write-Ok 'CrossService.exe (cross-process relay)'
} else {
    Write-Warn 'CrossService.exe missing: the remote suites will be skipped'
}

Write-Section 'summary'
if ($warnings.Count -gt 0) {
    foreach ($warning in $warnings) { Write-Warn $warning }
}
if ($failures.Count -eq 0) {
    Write-Host '  environment ready' -ForegroundColor Green
    Write-Host ''
    exit 0
}
foreach ($failure in $failures) { Write-Fail $failure }
Write-Host ''
exit 1
