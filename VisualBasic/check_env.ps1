<#
.SYNOPSIS
    Verifies everything the LingoFuse Visual Basic .NET binding needs.

.DESCRIPTION
    Read this before build.ps1 when a build or a test misbehaves on a new
    machine: it checks the host, the .NET toolchain, the artifact root, the
    project layout, the native payload, the exports the binding calls, whether
    that payload actually loads, the shared-memory scratch that LingoFuse leaves
    behind, and the foreign peers the interoperability matrix needs.

    Nothing is written outside temp\: the only side effect is a short-lived probe
    file used to prove the artifact root is writable, plus one LoadLibrary /
    FreeLibrary pair on the native DLL.

    Sections mirror the other bindings in this repository (kotlinc, ts, dart):

        host / dotnet sdk / dotnet runtime / artifact root / project layout
        native payload / exports / load probe / native scratch / peers
        leftover processes / summary

    Hard requirements fail the run (exit 1). Optional pieces warn: the binding
    still builds, only the affected suites are skipped.

.PARAMETER Dotnet
    Path to dotnet.exe. Defaults to PATH.

.PARAMETER BinaryDir
    Directory holding the native payload. Defaults to ..\Binary, the repository
    layout that LfNative's own resolver walks up to.

.PARAMETER TempRoot
    Artifact root to probe. Defaults to temp\ next to this script.

.PARAMETER SkipLoadProbe
    Do not load the native DLL into the current PowerShell process. Useful when
    another LingoFuse service is being debugged and you do not want a second
    loader in the picture.

.PARAMETER SkipPeers
    Do not check the Python / Pascal / C++ peers and their runtimes.

.EXAMPLE
    .\check_env.ps1
    .\check_env.ps1 -SkipPeers
    .\check_env.ps1 -Dotnet 'C:\Program Files\dotnet\dotnet.exe' -Verbose

.NOTES
    Exit code: 0 = ready, 1 = at least one hard requirement is missing.
#>
[CmdletBinding()]
param(
    [string]$Dotnet = '',
    [string]$BinaryDir = '',
    [string]$TempRoot = '',
    [switch]$SkipLoadProbe,
    [switch]$SkipPeers
)

$ErrorActionPreference = 'Stop'

$root = $PSScriptRoot
$repoRoot = Split-Path $root -Parent

if ([string]::IsNullOrWhiteSpace($BinaryDir)) {
    $BinaryDir = Join-Path $repoRoot 'Binary'
}
if ([string]::IsNullOrWhiteSpace($TempRoot)) {
    $TempRoot = Join-Path $root 'temp'
}

$script:failures = New-Object System.Collections.Generic.List[string]
$script:warnings = New-Object System.Collections.Generic.List[string]

# ---------------------------------------------------------------------------
# Output helpers - same vocabulary as build.ps1 / clean.ps1 / test.ps1
# ---------------------------------------------------------------------------

function Step([string]$text) {
    Write-Host ''
    Write-Host "== $text ==" -ForegroundColor Cyan
}

function Ok([string]$text) { Write-Host "  [ok]   $text" -ForegroundColor Green }
function Warn([string]$text) { Write-Host "  [warn] $text" -ForegroundColor Yellow; $script:warnings.Add($text) }
function Bad([string]$text) { Write-Host "  [fail] $text" -ForegroundColor Red; $script:failures.Add($text) }
function Note([string]$text) { Write-Host "         $text" -ForegroundColor DarkGray }

function Format-Size([double]$bytes) {
    if ($bytes -ge 1GB) { return ('{0:N2} GB' -f ($bytes / 1GB)) }
    if ($bytes -ge 1MB) { return ('{0:N1} MB' -f ($bytes / 1MB)) }
    if ($bytes -ge 1KB) { return ('{0:N0} KB' -f ($bytes / 1KB)) }
    return ('{0:N0} B' -f $bytes)
}

# ---------------------------------------------------------------------------
# PE export reader
#
# The binding binds by name at run time, so a payload that is present but built
# from another header revision fails only at the first call. Reading the export
# table here turns that into a build-machine check. Pure PowerShell on purpose:
# no compiler, no dumpbin, no extra tool to install.
# ---------------------------------------------------------------------------

function Read-PeExports {
    param([string]$Path)

    $bytes = [System.IO.File]::ReadAllBytes($Path)
    if ($bytes.Length -lt 0x40) { throw 'file too small to be a PE image' }
    if ($bytes[0] -ne 0x4D -or $bytes[1] -ne 0x5A) { throw 'missing MZ signature' }

    $peOffset = [BitConverter]::ToInt32($bytes, 0x3C)
    if ($peOffset -le 0 -or $peOffset + 24 -ge $bytes.Length) { throw 'bad e_lfanew' }
    if ($bytes[$peOffset] -ne 0x50 -or $bytes[$peOffset + 1] -ne 0x45) { throw 'missing PE signature' }

    $coff = $peOffset + 4
    $sectionCount = [BitConverter]::ToUInt16($bytes, $coff + 2)
    $optionalSize = [BitConverter]::ToUInt16($bytes, $coff + 16)
    $optional = $coff + 20
    $magic = [BitConverter]::ToUInt16($bytes, $optional)
    if ($magic -eq 0x20B) { $directoryOffset = $optional + 0x70 }
    elseif ($magic -eq 0x10B) { $directoryOffset = $optional + 0x60 }
    else { throw ("unknown optional header magic 0x{0:X}" -f $magic) }

    $exportRva = [BitConverter]::ToUInt32($bytes, $directoryOffset)
    $exportSize = [BitConverter]::ToUInt32($bytes, $directoryOffset + 4)
    if ($exportRva -eq 0) { throw 'no export directory' }

    $sections = @()
    $sectionTable = $optional + $optionalSize
    for ($i = 0; $i -lt $sectionCount; $i++) {
        $entry = $sectionTable + ($i * 40)
        $sections += [pscustomobject]@{
            VirtualAddress = [BitConverter]::ToUInt32($bytes, $entry + 12)
            VirtualSize    = [BitConverter]::ToUInt32($bytes, $entry + 8)
            RawSize        = [BitConverter]::ToUInt32($bytes, $entry + 16)
            RawPointer     = [BitConverter]::ToUInt32($bytes, $entry + 20)
        }
    }

    $toOffset = {
        param([uint32]$rva)
        foreach ($section in $sections) {
            $span = [Math]::Max($section.VirtualSize, $section.RawSize)
            if ($rva -ge $section.VirtualAddress -and $rva -lt ($section.VirtualAddress + $span)) {
                return [int]($section.RawPointer + ($rva - $section.VirtualAddress))
            }
        }
        throw ("RVA 0x{0:X} is not mapped by any section" -f $rva)
    }

    $directory = & $toOffset $exportRva
    $nameCount = [BitConverter]::ToUInt32($bytes, $directory + 24)
    $namesRva = [BitConverter]::ToUInt32($bytes, $directory + 32)
    $namesOffset = & $toOffset $namesRva

    $names = New-Object System.Collections.Generic.List[string]
    for ($i = 0; $i -lt $nameCount; $i++) {
        $nameRva = [BitConverter]::ToUInt32($bytes, $namesOffset + ($i * 4))
        $offset = & $toOffset $nameRva
        $end = $offset
        while ($end -lt $bytes.Length -and $bytes[$end] -ne 0) { $end++ }
        $names.Add([System.Text.Encoding]::ASCII.GetString($bytes, $offset, $end - $offset))
    }

    [pscustomobject]@{
        Path        = $Path
        Is64Bit     = ($magic -eq 0x20B)
        ExportCount = $nameCount
        Names       = $names
    }
}

function Get-FileSha256([string]$Path) {
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
}

# ===========================================================================
# 1. host
# ===========================================================================

Write-Host '=== LingoFuse Visual Basic binding - check environment ===' -ForegroundColor White
Note "script root : $root"
Note "payload     : $BinaryDir"
Note "artifact    : $TempRoot"

Step 'host'

$hostIsWindows = ($PSVersionTable.PSEdition -eq 'Core') -and $IsWindows
if ($PSVersionTable.PSEdition -ne 'Core') {
    Warn ("PowerShell {0} (Desktop) - the scripts are written for pwsh 7" -f $PSVersionTable.PSVersion)
}
elseif (-not $hostIsWindows) {
    Bad 'this is not Windows; the payload is a Windows PE image'
}
else {
    Ok ("PowerShell {0} ({1})" -f $PSVersionTable.PSVersion, $PSVersionTable.PSEdition)
}

$osCaption = try {
    (Get-CimInstance -ClassName Win32_OperatingSystem -ErrorAction Stop).Caption
}
catch {
    [Environment]::OSVersion.VersionString
}
Ok ("{0} {1}" -f $osCaption, [Environment]::OSVersion.Version)

$arch = $env:PROCESSOR_ARCHITECTURE
$is64Process = [Environment]::Is64BitProcess
if ($arch -eq 'AMD64' -and $is64Process) {
    Ok "host is 64-bit x64, which is what LingoFuse64.dll needs"
}
else {
    Bad ("host is '$arch' and the process is 64-bit=$is64Process; the payload is x64 PE32+ only")
}

# ===========================================================================
# 2. dotnet SDK
# ===========================================================================

Step 'dotnet sdk'

$dotnetExe = $Dotnet
if ([string]::IsNullOrWhiteSpace($dotnetExe)) {
    $command = Get-Command dotnet -ErrorAction SilentlyContinue
    if ($null -ne $command) { $dotnetExe = $command.Source }
}

$sdkVersion = ''
if ([string]::IsNullOrWhiteSpace($dotnetExe) -or -not (Test-Path -LiteralPath $dotnetExe)) {
    Bad 'dotnet not found (pass -Dotnet, or install the .NET SDK 9 and add it to PATH)'
}
else {
    $sdkList = & $dotnetExe --list-sdks 2>&1 | Out-String
    $sdkVersions = @([regex]::Matches($sdkList, '(?m)^\s*(\d+\.\d+\.\d+[^\s]*)') | ForEach-Object { $_.Groups[1].Value })
    $majorNine = @($sdkVersions | Where-Object { [int]($_.Split('.')[0]) -ge 9 })
    if ($sdkVersions.Count -eq 0) {
        Bad "no .NET SDK installed ($dotnetExe)"
    }
    elseif ($majorNine.Count -eq 0) {
        Bad ("no SDK 9 or newer; found {0} - the projects target net9.0" -f ($sdkVersions -join ', '))
    }
    else {
        $sdkVersion = $majorNine[-1]
        Ok ("SDK {0} at {1}" -f $sdkVersion, $dotnetExe)
        if ($sdkVersions.Count -gt 1) {
            Note ("all SDKs: {0}" -f ($sdkVersions -join ', '))
        }
    }

    $runtimeList = & $dotnetExe --list-runtimes 2>&1 | Out-String
    $runtimeVersions = @([regex]::Matches($runtimeList, '(?m)^Microsoft\.NETCore\.App\s+(\d+\.\d+\.\d+[^\s]*)') |
        ForEach-Object { $_.Groups[1].Value })
    $runtimeNine = @($runtimeVersions | Where-Object { [int]($_.Split('.')[0]) -ge 9 })
    if ($runtimeNine.Count -eq 0) {
        Bad 'Microsoft.NETCore.App 9.x is not installed: the test binary cannot start'
    }
    else {
        Ok ("runtime Microsoft.NETCore.App {0}" -f $runtimeNine[-1])
    }

    $info = & $dotnetExe --info 2>&1 | Out-String
    if ($info -match 'RID:\s*(\S+)') {
        $rid = $Matches[1]
        if ($rid -eq 'win-x64') { Ok "RID $rid" }
        else { Warn "RID is '$rid'; only win-x64 has a tested payload" }
    }
}

# ===========================================================================
# 3. dotnet runtime environment
# ===========================================================================

Step 'dotnet runtime'

# AnyCPU assemblies follow the host, and a 64-bit host is required for the
# 64-bit payload. These are the knobs that silently change which runtime loads.
if ($env:DOTNET_ROLL_FORWARD) {
    Warn ("DOTNET_ROLL_FORWARD={0} is set; it can pull a different major runtime" -f $env:DOTNET_ROLL_FORWARD)
}
else {
    Ok 'DOTNET_ROLL_FORWARD is not set (default policy applies)'
}

if ($env:COREHOST_TRACE -or $env:COREHOST_TRACEFILE) {
    Warn 'COREHOST_TRACE is set: every dotnet start will write a host trace'
}

$tfm = Join-Path $root 'src\LingoFuse.VB\LingoFuse.VB.vbproj'
if (Test-Path -LiteralPath $tfm) {
    $targetFramework = (Select-String -LiteralPath $tfm -Pattern '<TargetFramework>([^<]+)</TargetFramework>' |
        Select-Object -First 1)
    if ($null -ne $targetFramework) {
        Ok ("project targets {0}" -f $targetFramework.Matches[0].Groups[1].Value)
    }
}

# ===========================================================================
# 4. artifact root
# ===========================================================================

Step 'artifact root'

if (-not (Test-Path -LiteralPath $TempRoot)) {
    try {
        New-Item -ItemType Directory -Force -Path $TempRoot | Out-Null
    }
    catch {
        Bad ("cannot create '$TempRoot': {0}" -f $_.Exception.Message)
    }
}

if (Test-Path -LiteralPath $TempRoot) {
    try {
        $probe = Join-Path $TempRoot ('.env-probe-' + [Guid]::NewGuid().ToString('N'))
        Set-Content -LiteralPath $probe -Value 'ok' -Encoding ascii
        Remove-Item -LiteralPath $probe -Force
        Ok "writable: $TempRoot"
    }
    catch {
        Bad ("not writable: $TempRoot ({0})" -f $_.Exception.Message)
    }

    $volume = Get-PSDrive -Name ($TempRoot.Substring(0, 1)) -ErrorAction SilentlyContinue
    if ($null -ne $volume -and $null -ne $volume.Free) {
        $free = [double]$volume.Free
        if ($free -lt 2GB) {
            Bad ("only {0} free on {1}: - a LingoFuse service needs about 320 MB of scratch" -f (Format-Size $free), $volume.Name)
        }
        elseif ($free -lt 10GB) {
            Warn ("{0} free on {1}: a full test run needs roughly 20 GB of scratch" -f (Format-Size $free), $volume.Name)
        }
        else {
            Ok ("{0} free on {1}:" -f (Format-Size $free), $volume.Name)
        }
    }

    if ($TempRoot.Substring(0, 1) -ne $root.Substring(0, 1)) {
        Note 'temp is not on the script volume: the build still works, the paths differ from the defaults'
    }
    $existing = @(Get-ChildItem -LiteralPath $TempRoot -Recurse -File -Force -ErrorAction SilentlyContinue)
    if ($existing.Count -gt 0) {
        Note ("{0} file(s), {1} already under temp (clean.ps1 removes them)" -f $existing.Count,
            (Format-Size (($existing | Measure-Object Length -Sum).Sum)))
    }
}

# ===========================================================================
# 5. project layout
# ===========================================================================

Step 'project layout'

$required = @(
    'Directory.Build.props',
    'build.ps1',
    'clean.ps1',
    'test.ps1',
    'readme.md',
    'LingoFuse_VB_Complete_Guide.md',
    'docs\test-report.md',
    'src\LingoFuse.VB\LingoFuse.VB.vbproj',
    'src\LingoFuse.VB\LfFramework.vb',
    'src\LingoFuse.VB\LfApp.vb',
    'src\LingoFuse.VB\LfData.vb',
    'src\LingoFuse.VB\LfDiagnostics.vb',
    'src\LingoFuse.VB\LfExceptions.vb',
    'src\LingoFuse.VB\LfOptions.vb',
    'src\LingoFuse.VB\LfUid.vb',
    'src\LingoFuse.VB\LfUtf8.vb',
    'src\LingoFuse.VB\LfCallbackContext.vb',
    'src\LingoFuse.VB\Native\LfNative.vb',
    'src\LingoFuse.VB\Native\LfCallbacks.vb',
    'test\LingoFuse.VB.Tests\LingoFuse.VB.Tests.vbproj',
    'test\LingoFuse.VB.Tests\Program.vb',
    'test\LingoFuse.VB.Tests\TestRunner.vb',
    'test\LingoFuse.VB.Tests\TestsApp.vb',
    'test\LingoFuse.VB.Tests\TestsContract.vb',
    'test\LingoFuse.VB.Tests\TestsData.vb',
    'test\LingoFuse.VB.Tests\TestsNetwork.vb',
    'demos\CrossService\CrossService.vbproj',
    'demos\CrossService\Program.vb',
    'demos\CrossNode\CrossNode.vbproj',
    'demos\CrossNode\Program.vb',
    'demos\CrossCall\CrossCall.vbproj',
    'demos\CrossCall\Program.vb',
    'tools\interop-matrix.ps1',
    'tools\ipc-scratch.ps1'
)

$missing = @()
foreach ($relative in $required) {
    if (-not (Test-Path -LiteralPath (Join-Path $root $relative))) {
        $missing += $relative
    }
}
if ($missing.Count -eq 0) {
    Ok ("all {0} expected files are present" -f $required.Count)
}
else {
    foreach ($relative in $missing) { Bad "missing: $relative" }
}

# ===========================================================================
# 6. native payload
# ===========================================================================

Step 'native payload'

if (-not (Test-Path -LiteralPath $BinaryDir)) {
    Bad "payload directory not found: $BinaryDir"
}
else {
    $requiredDlls = @('LingoFuse64.dll', 'z_ipc_64.dll', 'mimalloc64.dll')
    $optionalDlls = @('mimalloc-redirect.dll', 'LingoFuse32.dll')

    $payloadPath = Join-Path $BinaryDir 'LingoFuse64.dll'
    foreach ($name in $requiredDlls) {
        $path = Join-Path $BinaryDir $name
        if (Test-Path -LiteralPath $path) {
            $item = Get-Item -LiteralPath $path
            Ok ("{0,-20} {1,10}  {2}" -f $name, (Format-Size $item.Length), $item.LastWriteTime.ToString('yyyy-MM-dd HH:mm'))
        }
        else {
            Bad "missing $name under $BinaryDir"
        }
    }
    foreach ($name in $optionalDlls) {
        $path = Join-Path $BinaryDir $name
        if (-not (Test-Path -LiteralPath $path)) {
            Note "$name not present (optional)"
        }
    }

    if (Test-Path -LiteralPath $payloadPath) {
        $hash = Get-FileSha256 $payloadPath
        $version = (Get-Item -LiteralPath $payloadPath).VersionInfo.FileVersion
        Ok ("sha256 {0}..." -f $hash.Substring(0, 16))
        if (-not [string]::IsNullOrWhiteSpace($version)) { Note "file version: $version" }

        # LfNative searches %LINGOFUSE_NATIVE_DIR% first, then the application
        # directory, then a 'Binary' folder found by walking up. A second copy
        # earlier in that order silently wins, and a stale copy looks exactly
        # like a binding bug at the first call.
        $shadow = @()
        $overrideDir = $env:LINGOFUSE_NATIVE_DIR
        if (-not [string]::IsNullOrWhiteSpace($overrideDir)) {
            $candidate = Join-Path $overrideDir 'LingoFuse64.dll'
            if (Test-Path -LiteralPath $candidate) { $shadow += $candidate }
            else { Warn "LINGOFUSE_NATIVE_DIR is set to '$overrideDir' but holds no LingoFuse64.dll" }
        }
        foreach ($entry in ($env:PATH -split ';')) {
            if ([string]::IsNullOrWhiteSpace($entry)) { continue }
            $candidate = Join-Path $entry.Trim('"') 'LingoFuse64.dll'
            if (Test-Path -LiteralPath $candidate) { $shadow += $candidate }
        }

        foreach ($candidate in $shadow) {
            if ([System.IO.Path]::GetFullPath($candidate) -eq [System.IO.Path]::GetFullPath($payloadPath)) { continue }
            $other = Get-FileSha256 $candidate
            if ($other -eq $hash) {
                Note ("same bytes also at {0} (harmless duplicate)" -f $candidate)
            }
            else {
                Warn ("a different LingoFuse64.dll is earlier in the search order: {0}" -f $candidate)
                Note ("  payload {0}... vs shadow {1}..." -f $hash.Substring(0, 12), $other.Substring(0, 12))
            }
        }
    }
}

# ===========================================================================
# 7. exports the binding calls
# ===========================================================================

Step 'exports'

$nativeSource = Join-Path $root 'src\LingoFuse.VB\Native\LfNative.vb'
$payloadPath = Join-Path $BinaryDir 'LingoFuse64.dll'

if (-not (Test-Path -LiteralPath $payloadPath)) {
    Warn 'no payload, export check skipped'
}
elseif (-not (Test-Path -LiteralPath $nativeSource)) {
    Warn 'LfNative.vb not found, export check skipped'
}
else {
    try {
        $exports = Read-PeExports -Path $payloadPath
        if ($exports.Is64Bit) { Ok ("PE32+ image with {0} exports" -f $exports.ExportCount) }
        else { Bad 'payload is a 32-bit PE image, the binding needs PE32+' }

        # Every LF_* name the loader mentions must exist as an export. Doc
        # comments mention symbols too (a P2P app name, for example), so the
        # comment lines are dropped before the scan.
        $sourceText = (Get-Content -LiteralPath $nativeSource |
            Where-Object { $_.TrimStart() -notmatch "^'" }) -join "`n"
        $referenced = @([regex]::Matches($sourceText, '\bLF_[A-Za-z0-9_]{2,}') |
            ForEach-Object { $_.Value } | Sort-Object -Unique)
        $exported = @($exports.Names)
        $absent = @($referenced | Where-Object { $exported -notcontains $_ })

        if ($absent.Count -eq 0) {
            Ok ("all {0} LF_* entry points named in LfNative.vb are exported" -f $referenced.Count)
        }
        elseif ($absent.Count -eq $referenced.Count) {
            Bad 'the payload exports none of the entry points this binding calls: not a LingoFuse64.dll build'
        }
        else {
            Bad ("{0} of {1} entry points are missing from the payload" -f $absent.Count, $referenced.Count)
            foreach ($name in ($absent | Select-Object -First 8)) { Note $name }
            if ($absent.Count -gt 8) { Note ("... and {0} more" -f ($absent.Count - 8)) }
        }

        $unused = @($exported | Where-Object { $_ -like 'LF_*' -and $referenced -notcontains $_ })
        if ($unused.Count -gt 0) {
            Note ("{0} export(s) the binding does not call: {1}" -f $unused.Count, ($unused -join ', '))
        }
    }
    catch {
        Bad ("cannot read the export table: {0}" -f $_.Exception.Message)
    }
}

# ===========================================================================
# 8. load probe
# ===========================================================================

Step 'load probe'

if ($SkipLoadProbe) {
    Note 'skipped by -SkipLoadProbe'
}
elseif (-not (Test-Path -LiteralPath $payloadPath)) {
    Warn 'no payload, load probe skipped'
}
else {
    $handle = [IntPtr]::Zero
    try {
        $handle = [System.Runtime.InteropServices.NativeLibrary]::Load($payloadPath)
        Ok ("NativeLibrary.Load succeeded from {0}" -f (Split-Path $payloadPath -Parent))

        # Binding one export proves the export table is reachable through the
        # real loader, not just through the bytes we parsed above.
        $probe = [IntPtr]::Zero
        if ([System.Runtime.InteropServices.NativeLibrary]::TryGetExport($handle, 'LF_CheckMainThread', [ref]$probe)) {
            Ok 'LF_CheckMainThread resolves through the loader'
            Note 'the loader leaves a small resp_*.queue file in the scratch directory (0.1 MB, cleaned with the rest)'
        }
        else {
            Bad 'LF_CheckMainThread is not resolvable through the loader'
        }
    }
    catch {
        $message = $_.Exception.Message
        if ($message -match '0x8007007E|module could not be found') {
            Bad 'the payload loads but a dependency is missing (z_ipc_64.dll / mimalloc64.dll next to it?)'
        }
        elseif ($message -match 'BadImageFormat|0x8007000B') {
            Bad 'wrong bitness: the process or the payload is not x64'
        }
        else {
            Bad ("load failed: {0}" -f $message)
        }
    }
    finally {
        if ($handle -ne [IntPtr]::Zero) {
            [System.Runtime.InteropServices.NativeLibrary]::Free($handle)
        }
    }
}

# ===========================================================================
# 9. native scratch
# ===========================================================================

Step 'native scratch'

# Every prepared service maps about 320 MB under %ProgramData%\boost_interprocess
# and the file outlives the process. 258 leftovers once filled the system drive
# and then *every* service, including the shipped test_lingofuse.exe, failed
# with 'Failed to create server'.
$scratchRoot = Join-Path $env:ProgramData 'boost_interprocess'
if (-not (Test-Path -LiteralPath $scratchRoot)) {
    Ok "no scratch directory yet ($scratchRoot)"
}
else {
    $files = @(Get-ChildItem -LiteralPath $scratchRoot -Recurse -File -Force -ErrorAction SilentlyContinue)
    if ($files.Count -eq 0) {
        Ok 'scratch directory is empty'
    }
    else {
        $bytes = [double](($files | Measure-Object Length -Sum).Sum)
        $newest = ($files | Sort-Object LastWriteTime -Descending | Select-Object -First 1).LastWriteTime
        $line = "{0} file(s), {1}, newest {2:HH:mm}" -f $files.Count, (Format-Size $bytes), $newest
        if ($bytes -gt 60GB) {
            Bad "$line - the system drive cannot take another full run"
        }
        elseif ($bytes -gt 20GB) {
            Warn "$line - a full run needs about 20 GB, reclaim first"
        }
        else {
            Ok $line
        }
        Note ("reclaim: {0} -OlderThanMinutes 1   (or clean.ps1)" -f (Join-Path $root 'tools\ipc-scratch.ps1'))
    }
}

# ===========================================================================
# 10. peers for the interoperability matrix
# ===========================================================================

Step 'peers'

if ($SkipPeers) {
    Note 'skipped by -SkipPeers'
}
else {
    $binaryPeers = @('CrossService.exe', 'CrossNode.exe', 'CrossCall.exe')
    $presentBinary = @()
    foreach ($name in $binaryPeers) {
        if (Test-Path -LiteralPath (Join-Path $BinaryDir $name)) { $presentBinary += $name }
    }
    if ($presentBinary.Count -eq $binaryPeers.Count) {
        Ok ("C++ peers: {0}" -f ($binaryPeers -join ', '))
    }
    else {
        Warn ("C++ peers missing: {0} (scenarios 1-3 need them)" -f
            (($binaryPeers | Where-Object { $presentBinary -notcontains $_ }) -join ', '))
    }

    $python = Get-Command python -ErrorAction SilentlyContinue
    $pyNode = Join-Path $repoRoot 'py\cross\cross_node.py'
    $pyCall = Join-Path $repoRoot 'py\cross\cross_call.py'
    if ($null -eq $python) {
        Warn 'python not on PATH (scenarios 4-5 will be skipped)'
    }
    elseif (-not (Test-Path -LiteralPath $pyNode) -or -not (Test-Path -LiteralPath $pyCall)) {
        Warn 'py\cross\cross_node.py or cross_call.py missing (scenarios 4-5 will be skipped)'
    }
    else {
        # 'python' is often an App Execution Alias, which has no Source path;
        # in that case let the shell resolve the name.
        $pythonExe = if ($python.CommandType -eq 'Application' -and $python.Source) { $python.Source } else { 'python' }
        $pyVersion = ''
        try {
            $pyVersion = (& $pythonExe --version 2>&1 | Out-String).Trim()
        }
        catch {
            $pyVersion = ''
        }
        if ([string]::IsNullOrWhiteSpace($pyVersion)) {
            Warn ("'{0}' is on PATH but does not answer --version (scenarios 4-5 will be skipped)" -f $python.Name)
        }
        else {
            Ok ("{0} at {1}" -f $pyVersion, $pythonExe)
        }
    }

    $pasNode = Join-Path $repoRoot 'pascal\cross_demo\cross_node.exe'
    $pasCall = Join-Path $repoRoot 'pascal\cross_demo\cross_call.exe'
    if ((Test-Path -LiteralPath $pasNode) -and (Test-Path -LiteralPath $pasCall)) {
        Ok 'Pascal peers: pascal\cross_demo\cross_node.exe, cross_call.exe'
    }
    else {
        Warn 'Pascal peers missing (scenarios 6-7 will be skipped)'
    }

    $shipped = Join-Path $BinaryDir 'test_lingofuse.exe'
    if (Test-Path -LiteralPath $shipped) {
        Ok 'native reference suite: Binary\test_lingofuse.exe'
    }
    else {
        Note 'Binary\test_lingofuse.exe not present (optional reference suite)'
    }
}

# ===========================================================================
# 11. leftover processes
# ===========================================================================

Step 'leftover processes'

# A demo that is still exiting maps LingoFuse.VB.dll inside temp\bin, and the
# next build then fails with MSB3021/MSB3027 until the process is gone.
$pattern = '^(LingoFuse\.VB|CrossService|CrossNode|CrossCall)'
$leftovers = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match $pattern })
if ($leftovers.Count -eq 0) {
    Ok 'no binding process is running'
}
else {
    Warn ("{0} process(es) still running: {1}" -f $leftovers.Count,
        (($leftovers | ForEach-Object { "$($_.ProcessName)($($_.Id))" }) -join ', '))
    Note 'they lock temp\bin; stop them before build.ps1 (Stop-Process -Id ...)'
}

# ===========================================================================
# 12. summary
# ===========================================================================

Step 'summary'

if ($script:warnings.Count -gt 0) {
    Note ("{0} warning(s)" -f $script:warnings.Count)
}
if ($script:failures.Count -eq 0) {
    if ($script:warnings.Count -eq 0) {
        Write-Host '  environment ready' -ForegroundColor Green
    }
    else {
        Write-Host '  environment ready (warnings above are optional pieces)' -ForegroundColor Green
    }
    Write-Host ''
    exit 0
}

Write-Host ("  {0} hard requirement(s) missing" -f $script:failures.Count) -ForegroundColor Red
foreach ($failure in $script:failures) { Note $failure }
Write-Host ''
exit 1
