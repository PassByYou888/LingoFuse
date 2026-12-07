# =============================================================================
# _lf_env.ps1 -- shared helpers for check_env.ps1 / build.ps1 / clean.ps1 /
#                test.ps1
#
# Dot-source this file; do not run it directly.
#
# Every helper resolves paths RELATIVE to this script's directory, so the whole
# `nim/` folder can be copied anywhere (another drive, another machine) and the
# scripts keep working. Nothing here hard-codes an absolute path; the only
# absolute-looking values are *search candidates* for the toolchain, and the
# first existing one wins.
# =============================================================================

$ErrorActionPreference = 'Stop'

# Repository layout, resolved from this file's location:
#   <root>\nim\_lf_env.ps1        <- this file
#   <root>\nim\src\lingofuse\...  <- the binding
#   <root>\nim\examples\...       <- runnable demos
#   <root>\nim\tests\...          <- test programs
#   <root>\nim\temp\...           <- ALL build output, caches and logs
#   <root>\Binary\LingoFuse64.dll <- the runtime
$script:LfRoot      = $PSScriptRoot
$script:LfSrcDir    = Join-Path $PSScriptRoot 'src'
$script:LfTestsDir  = Join-Path $PSScriptRoot 'tests'
$script:LfExamples  = Join-Path $PSScriptRoot 'examples'
$script:LfTempDir   = Join-Path $PSScriptRoot 'temp'
$script:LfBuildDir  = Join-Path $LfTempDir 'build'
$script:LfCacheDir  = Join-Path $LfTempDir 'nimcache'
$script:LfLogDir    = Join-Path $LfTempDir 'logs'

$script:LfDllName   = 'LingoFuse64.dll'
$script:LfAuxDlls   = @('z_ipc_64.dll', 'mimalloc64.dll')

function Write-LfHeader {
    param([string]$Text)
    Write-Host ''
    Write-Host ('=' * 72) -ForegroundColor DarkCyan
    Write-Host "  $Text" -ForegroundColor Cyan
    Write-Host ('=' * 72) -ForegroundColor DarkCyan
}

function Write-LfOk   { param([string]$T) Write-Host "[ OK ] $T" -ForegroundColor Green }
function Write-LfFail { param([string]$T) Write-Host "[FAIL] $T" -ForegroundColor Red }
function Write-LfInfo { param([string]$T) Write-Host "[INFO] $T" -ForegroundColor Gray }
function Write-LfWarn { param([string]$T) Write-Host "[WARN] $T" -ForegroundColor Yellow }

function Resolve-LfNim {
    <#
      Finds nim.exe without hard-coding one installation.

      Order:
        1. an explicit -NimPath argument passed by the caller
        2. $env:LF_NIM (a full path to nim.exe or to its bin directory)
        3. $env:NIM_HOME\bin\nim.exe
        4. nim.exe on PATH
        5. common install roots: C:\nim-*\bin, C:\tools\nim\bin, $env:USERPROFILE\scoop\apps\nim
      Returns $null when nothing is found; callers decide how to report it.
    #>
    param([string]$NimPath)

    if ($NimPath) {
        if (Test-Path -LiteralPath $NimPath -PathType Leaf) { return (Resolve-Path -LiteralPath $NimPath).Path }
        $probe = Join-Path $NimPath 'nim.exe'
        if (Test-Path -LiteralPath $probe) { return (Resolve-Path -LiteralPath $probe).Path }
    }
    if ($env:LF_NIM) {
        if (Test-Path -LiteralPath $env:LF_NIM -PathType Leaf) { return (Resolve-Path -LiteralPath $env:LF_NIM).Path }
        $probe = Join-Path $env:LF_NIM 'nim.exe'
        if (Test-Path -LiteralPath $probe) { return (Resolve-Path -LiteralPath $probe).Path }
    }
    if ($env:NIM_HOME) {
        $probe = Join-Path $env:NIM_HOME 'bin\nim.exe'
        if (Test-Path -LiteralPath $probe) { return (Resolve-Path -LiteralPath $probe).Path }
    }
    $cmd = Get-Command nim.exe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }

    $candidates = @()
    $candidates += (Get-ChildItem -Path 'C:\' -Filter 'nim-*' -Directory -ErrorAction SilentlyContinue |
                    ForEach-Object { Join-Path $_.FullName 'bin\nim.exe' })
    $candidates += 'C:\tools\nim\bin\nim.exe'
    $candidates += (Join-Path $env:USERPROFILE 'scoop\apps\nim\current\nim.exe')
    foreach ($c in $candidates) {
        if ($c -and (Test-Path -LiteralPath $c)) { return $c }
    }
    return $null
}

function Test-LfGccUsable {
    <#
      Decides whether a gcc.exe can actually build Nim's C output.

      Version numbers alone are not enough: FPC ships a gcc 2.95 stub inside its
      bin\x86_64-win64 directory, and that one has no Windows SDK headers at all
      (no limits.h, no windows.h), so every compile fails with a wall of
      "No such file or directory". The only reliable test is to compile a file
      that includes what nimbase.h needs.
    #>
    param([string]$GccExe)

    if (-not (Test-Path -LiteralPath $GccExe)) { return $false }
    $probeDir = Join-Path ([System.IO.Path]::GetTempPath()) ('lf_gcc_probe_' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    try {
        New-Item -ItemType Directory -Path $probeDir -Force | Out-Null
        $src = Join-Path $probeDir 'probe.c'
        $obj = Join-Path $probeDir 'probe.o'
        "#include <stddef.h>`n#include <limits.h>`n#include <string.h>`n#include <windows.h>`nint main(void){return 0;}`n" |
            Set-Content -LiteralPath $src -Encoding ASCII
        $null = & $GccExe -c $src -o $obj 2>&1
        return ($LASTEXITCODE -eq 0)
    } catch {
        return $false
    } finally {
        Remove-Item -LiteralPath $probeDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Resolve-LfGcc {
    <#
      Finds a WORKING C compiler for Nim's C backend.

      Candidates are tried in a fixed preference order and each one is verified
      with Test-LfGccUsable, because several installations on a developer box
      look plausible but cannot compile anything (notably the gcc stub inside a
      FPC/Lazarus tree). Returns the directory to prepend to PATH, or $null.

      Order:
        1. every gcc.exe already on PATH (first usable wins)
        2. a standalone mingw-w64 install
        3. MSYS2
        4. a mingw bundled inside the Nim distribution
        5. the FPC stub -- last, and only if it actually works
    #>
    param([string]$NimExe)

    $dirs = @()
    foreach ($cmdObj in @(Get-Command gcc.exe -All -ErrorAction SilentlyContinue)) {
        if ($cmdObj.Source) { $dirs += (Split-Path -Parent $cmdObj.Source) }
    }
    $dirs += @(
        'C:\mingw64\bin',
        'C:\msys64\mingw64\bin',
        'C:\TDM-GCC-64\bin',
        'C:\lazarus\fpc\3.2.2\bin\x86_64-win64'
    )
    if ($NimExe) {
        $nimRoot = Split-Path -Parent (Split-Path -Parent $NimExe)
        $dist = Join-Path $nimRoot 'dist'
        if (Test-Path -LiteralPath $dist) {
            $hit = Get-ChildItem -Path $dist -Filter 'gcc.exe' -Recurse -ErrorAction SilentlyContinue |
                   Select-Object -First 1
            if ($hit) { $dirs += (Split-Path -Parent $hit.FullName) }
        }
    }

    $seen = @{}
    foreach ($d in $dirs) {
        if (-not $d) { continue }
        $key = $d.ToLowerInvariant()
        if ($seen.ContainsKey($key)) { continue }
        $seen[$key] = $true
        $gcc = Join-Path $d 'gcc.exe'
        if (Test-LfGccUsable -GccExe $gcc) { return $d }
    }
    return $null
}

function Resolve-LfBinary {
    <#
      Locates the directory that holds LingoFuse64.dll.

      Default: <root>\Binary (the repository layout). Override with
      -BinaryDir or $env:LF_BINARY when the runtime lives elsewhere.
    #>
    param([string]$BinaryDir)

    $candidates = @()
    if ($BinaryDir) { $candidates += $BinaryDir }
    if ($env:LF_BINARY) { $candidates += $env:LF_BINARY }
    $candidates += (Join-Path (Split-Path -Parent $LfRoot) 'Binary')
    $candidates += $LfRoot
    foreach ($c in $candidates) {
        if ($c -and (Test-Path -LiteralPath (Join-Path $c $LfDllName))) {
            return (Resolve-Path -LiteralPath $c).Path
        }
    }
    return $null
}

function Initialize-LfTemp {
    foreach ($d in @($LfTempDir, $LfBuildDir, $LfCacheDir, $LfLogDir)) {
        if (-not (Test-Path -LiteralPath $d)) {
            New-Item -ItemType Directory -Path $d -Force | Out-Null
        }
    }
}

function Copy-LfRuntime {
    <#
      Copies the runtime DLLs next to a built executable.

      The loader searches the executable's own directory first, which is why a
      copy here makes `.\cross_call.exe` runnable with no PATH changes. Returns
      $true when every required DLL is present afterwards.
    #>
    param([string]$BinaryDir, [string]$TargetDir)

    if (-not $BinaryDir) { return $false }
    if (-not (Test-Path -LiteralPath $TargetDir)) {
        New-Item -ItemType Directory -Path $TargetDir -Force | Out-Null
    }
    $names = @($LfDllName) + $LfAuxDlls
    foreach ($n in $names) {
        $src = Join-Path $BinaryDir $n
        if (Test-Path -LiteralPath $src) {
            Copy-Item -LiteralPath $src -Destination (Join-Path $TargetDir $n) -Force
        }
    }
    return (Test-Path -LiteralPath (Join-Path $TargetDir $LfDllName))
}

function Invoke-LfNim {
    <#
      Runs the compiler with the flags this project standardises on.

        --path:src        the binding
        --path:tests      testutil
        --nimcache:temp   ALL intermediate files stay inside temp\
        --outdir:temp     binaries land in temp\build
        --hints:off       the compiler's progress spam is not useful here

      Returns the compiler's exit code.
    #>
    param(
        [string]$NimExe,
        [string]$SourceFile,
        [string]$ExtraPaths = '',
        [switch]$Release
    )

    # NOTE: do NOT name this `$args` -- that is a PowerShell automatic variable.
    $nimArgs = @('c', '--hints:off', '--warnings:off',
              "--path:$LfSrcDir", '--path:tests',
              "--nimcache:$LfCacheDir", "--outdir:$LfBuildDir")
    if ($ExtraPaths) { $nimArgs += "--path:$ExtraPaths" }
    if ($Release) { $nimArgs += @('-d:release') }
    $nimArgs += $SourceFile

    & $NimExe @nimArgs
    return $LASTEXITCODE
}

function Stop-LfProcesses {
    <#
      Kills leftover demo processes.

      A previous run that was interrupted leaves an IPC queue occupied; the
      next run then spends its time cleaning up a zombie queue instead of
      testing. Called at the start of every script that launches processes.
    #>
    $names = @('cross_service', 'cross_node', 'cross_call',
               'test_e2e', 'CrossService', 'CrossNode', 'CrossCall')
    foreach ($n in $names) {
        Get-Process -Name $n -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    }
    Start-Sleep -Milliseconds 400
}

function Wait-LfApi {
    <#
      Waits until an executable has printed a readiness marker, or the timeout
      expires. Used instead of a fixed Sleep so the suite is not slower than it
      needs to be on a fast machine and not flaky on a slow one.
    #>
    param(
        [string]$LogFile,
        [string]$Pattern,
        [int]$TimeoutMs = 20000
    )
    $deadline = (Get-Date).AddMilliseconds($TimeoutMs)
    while ((Get-Date) -lt $deadline) {
        if (Test-Path -LiteralPath $LogFile) {
            $hit = Select-String -LiteralPath $LogFile -Pattern $Pattern -ErrorAction SilentlyContinue
            if ($hit) { return $true }
        }
        Start-Sleep -Milliseconds 250
    }
    return $false
}
