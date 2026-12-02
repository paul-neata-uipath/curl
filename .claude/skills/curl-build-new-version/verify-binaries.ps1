# Verifies the curl binaries of a Compiled folder (step 10 of the build recipe),
# for libcurl_x64.dll and libcurl_x86.dll. Each of the three checks of the
# recipe is done twice, with two different tools:
#
#   version   the version from the file properties is the expected one
#               - FileVersionInfo        (.NET, the version resource through the Windows API)
#               - Explorer properties    (what the Properties dialog of the file shows)
#   runtime   the binary is not linked on the C runtime (MSVCR, VCRUNTIME, UCRT)
#               - dumpbin /imports       (the command of the recipe)
#               - PE import table        (the import tables read from the file by this script)
#   manifest  a single RT_MANIFEST resource, with ID 2, holding the correct
#             side-by-side manifest
#               - resource API           (the resources enumerated through the Windows API)
#               - mt.exe                 (the manifest tool of the Windows SDK)
#
# It also checks that the Compiled folder has the files that must be committed.
#
# Usage (Windows PowerShell 5.1 or newer):
#   powershell -NoProfile -ExecutionPolicy Bypass -File verify-binaries.ps1 -CompiledDir Compiled -Version 8.23.0.1
#
# Prints one line for each check and tool:
#   PASS|FAIL|SKIP: <file>: <check> [<tool>]: <what was found>
# SKIP means the tool is not on this machine. Then the dumpbin.exe it used, one
# line for each check and tool with the command that repeats it by hand:
#   COMMAND: <check> [<tool>]: <the command, or what the script does itself>
# and a final line that starts with RESULT:. The result is PASSED when nothing
# failed and every check passed with at least one tool.
# Exit code: 0 passed, 1 failed, 2 error.

param(
    [Parameter(Mandatory = $true)][string]$CompiledDir,
    [Parameter(Mandatory = $true)][string]$Version,
    # Found with vswhere when it is not given.
    [string]$Dumpbin,
    # Found in the Windows SDK when it is not given.
    [string]$Mt
)

$ErrorActionPreference = 'Stop'
$script:failed = $false
$script:passedChecks = @{}

function Write-Check([string]$state, [string]$file, [string]$check, [string]$tool, [string]$text) {
    Write-Output "${state}: ${file}: $check [$tool]: $text"
    if ($state -eq 'FAIL') { $script:failed = $true }
    if ($state -eq 'PASS') { $script:passedChecks["$file/$check"] = $true }
}

function Get-State([bool]$ok) {
    if ($ok) { return 'PASS' }
    return 'FAIL'
}

function Stop-WithError([string]$text) {
    Write-Output "RESULT: ERROR: $text"
    exit 2
}

# The dumpbin.exe of the newest Visual Studio, from its newest toolset (v145,
# the one curl is built with).
function Find-Dumpbin {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (-not (Test-Path $vswhere)) { return $null }
    $vsPath = & $vswhere -latest -prerelease -products '*' -property installationPath | Select-Object -First 1
    if (-not $vsPath) { return $null }
    $found = @(Get-ChildItem (Join-Path $vsPath 'VC\Tools\MSVC\*\bin\Hostx64\x86\dumpbin.exe') -ErrorAction SilentlyContinue |
        Sort-Object { [version]$_.Directory.Parent.Parent.Parent.Name })
    if ($found.Count -eq 0) { return $null }
    return $found[-1].FullName
}

# The mt.exe of the newest Windows SDK.
function Find-Mt {
    $found = @(Get-ChildItem (Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\bin\*\x64\mt.exe') -ErrorAction SilentlyContinue |
        Sort-Object { [version]$_.Directory.Parent.Name })
    if ($found.Count -eq 0) { return $null }
    return $found[-1].FullName
}

# The version the Properties dialog of Explorer shows for a file.
function Get-ExplorerFileVersion([string]$path) {
    $shell = New-Object -ComObject Shell.Application
    $item = $shell.Namespace((Split-Path $path)).ParseName((Split-Path $path -Leaf))
    return [string]$item.ExtendedProperty('System.FileVersion')
}

# The names of the DLLs a binary imports, read from its import table and its
# delay-load import table.
function Get-PeImports([string]$path) {
    $bytes = [IO.File]::ReadAllBytes($path)
    $pe = [BitConverter]::ToInt32($bytes, 0x3C)
    if ([BitConverter]::ToUInt32($bytes, $pe) -ne 0x4550) { throw "$path is not a PE file" }
    $sectionCount = [BitConverter]::ToUInt16($bytes, $pe + 6)
    $optionalHeader = $pe + 24
    $sections = $optionalHeader + [BitConverter]::ToUInt16($bytes, $pe + 20)
    # The data directories start after 112 bytes in a 64-bit (PE32+) header, 96 in a 32-bit one.
    $directories = $optionalHeader + 96
    if ([BitConverter]::ToUInt16($bytes, $optionalHeader) -eq 0x20B) { $directories = $optionalHeader + 112 }

    $toOffset = {
        param([long]$rva)
        for ($i = 0; $i -lt $sectionCount; $i++) {
            $section = $sections + 40 * $i
            [long]$start = [BitConverter]::ToUInt32($bytes, $section + 12)
            [long]$size = [Math]::Max([BitConverter]::ToUInt32($bytes, $section + 8), [BitConverter]::ToUInt32($bytes, $section + 16))
            if ($rva -ge $start -and $rva -lt $start + $size) {
                return [int]($rva - $start + [BitConverter]::ToUInt32($bytes, $section + 20))
            }
        }
        throw "address $rva of $path is in no section"
    }

    $names = @()
    # Directory 1: imports, 20 bytes each, the name at 12. Directory 13: delay-load imports, 32 bytes each, the name at 4.
    foreach ($table in @(@{ Index = 1; Size = 20; Name = 12 }, @{ Index = 13; Size = 32; Name = 4 })) {
        [long]$tableRva = [BitConverter]::ToUInt32($bytes, $directories + 8 * $table.Index)
        if ($tableRva -eq 0) { continue }
        $entry = & $toOffset $tableRva
        while ($true) {
            [long]$nameRva = [BitConverter]::ToUInt32($bytes, $entry + $table.Name)
            if ($nameRva -eq 0) { break }
            $start = & $toOffset $nameRva
            $end = [Array]::IndexOf($bytes, [byte]0, $start)
            $names += [Text.Encoding]::ASCII.GetString($bytes, $start, $end - $start)
            $entry += $table.Size
        }
    }
    return $names
}

# Says in one line what a side-by-side manifest holds, and whether it is the
# correct one for the binary.
function Test-Manifest([string]$xmlText, [string]$name, [string]$processor) {
    try {
        $manifest = [xml]$xmlText
    } catch {
        return @{ Ok = $false; Text = "the manifest is not valid XML: $xmlText" }
    }
    $identity = $manifest.assembly.assemblyIdentity
    $ok = $identity.name -eq $name -and $identity.version -eq $Version -and
        $identity.processorArchitecture -eq $processor -and $manifest.assembly.file.name -eq "$name.dll"
    return @{
        Ok   = $ok
        Text = "name=$($identity.name) version=$($identity.version) processorArchitecture=$($identity.processorArchitecture) file=$($manifest.assembly.file.name)"
    }
}

# Reads the RT_MANIFEST resources of a binary without running any of its code.
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;

public static class CurlManifestReader
{
    delegate bool EnumResNameProc(IntPtr module, IntPtr type, IntPtr name, IntPtr param);

    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern IntPtr LoadLibraryEx(string fileName, IntPtr reserved, uint flags);
    [DllImport("kernel32.dll")]
    static extern bool FreeLibrary(IntPtr module);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern bool EnumResourceNames(IntPtr module, IntPtr type, EnumResNameProc callback, IntPtr param);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern IntPtr FindResource(IntPtr module, IntPtr name, IntPtr type);
    [DllImport("kernel32.dll")]
    static extern IntPtr LoadResource(IntPtr module, IntPtr resource);
    [DllImport("kernel32.dll")]
    static extern IntPtr LockResource(IntPtr data);
    [DllImport("kernel32.dll")]
    static extern uint SizeofResource(IntPtr module, IntPtr resource);

    // Returns "<resource id>\t<manifest xml>" for each RT_MANIFEST resource.
    public static string[] Read(string path)
    {
        const uint LOAD_LIBRARY_AS_DATAFILE = 0x02;
        const uint LOAD_LIBRARY_AS_IMAGE_RESOURCE = 0x20;
        IntPtr rtManifest = (IntPtr)24;

        IntPtr module = LoadLibraryEx(path, IntPtr.Zero, LOAD_LIBRARY_AS_DATAFILE | LOAD_LIBRARY_AS_IMAGE_RESOURCE);
        if (module == IntPtr.Zero)
            throw new Win32Exception(Marshal.GetLastWin32Error());

        List<string> manifests = new List<string>();
        try
        {
            EnumResourceNames(module, rtManifest, delegate(IntPtr m, IntPtr type, IntPtr name, IntPtr param)
            {
                IntPtr resource = FindResource(m, name, type);
                byte[] data = new byte[SizeofResource(m, resource)];
                Marshal.Copy(LockResource(LoadResource(m, resource)), data, 0, data.Length);
                manifests.Add(name.ToInt64() + "\t" + Encoding.UTF8.GetString(data));
                return true;
            }, IntPtr.Zero);
        }
        finally
        {
            FreeLibrary(module);
        }
        return manifests.ToArray();
    }
}
'@

if ($Version -notmatch '^\d+\.\d+\.\d+\.[1-9]\d*$') { Stop-WithError "the version must have four numbers, the fourth not 0, like 8.23.0.1: '$Version'" }
if (-not (Test-Path $CompiledDir -PathType Container)) { Stop-WithError "the folder '$CompiledDir' does not exist" }
$CompiledDir = (Get-Item -LiteralPath $CompiledDir).FullName
# The long form of the path: Explorer does not take a short (8.3) one, such as C:\Users\PAUL~1.NEA.
Add-Type -Namespace CurlVerify -Name Native -MemberDefinition '[DllImport("kernel32.dll", CharSet = CharSet.Unicode)] public static extern uint GetLongPathName(string shortPath, System.Text.StringBuilder longPath, uint size);'
$longPath = New-Object Text.StringBuilder 1024
if ([CurlVerify.Native]::GetLongPathName($CompiledDir, $longPath, 1024) -gt 0) { $CompiledDir = $longPath.ToString() }

if (-not $Dumpbin) { $Dumpbin = Find-Dumpbin }
if ($Dumpbin -and -not (Test-Path $Dumpbin)) { $Dumpbin = $null }
if (-not $Mt) { $Mt = Find-Mt }
if ($Mt -and -not (Test-Path $Mt)) { $Mt = $null }

# --- The files that must be committed ----------------------------------------
$expectedFiles = @(
    "UiPath.Curl.$Version.nupkg", "UiPath.Curl.$Version.symbols.nupkg", 'curl.targets', 'curl\curl.h',
    'libcurl_x64.dll', 'libcurl_x64.lib', 'libcurl_x64.pdb',
    'libcurl_x86.dll', 'libcurl_x86.lib', 'libcurl_x86.pdb'
)
foreach ($file in $expectedFiles) {
    $present = Test-Path (Join-Path $CompiledDir $file) -PathType Leaf
    Write-Check (Get-State $present) $file 'file' 'Compiled folder' $(if ($present) { 'present' } else { 'missing' })
}
$otherPackages = @(Get-ChildItem (Join-Path $CompiledDir '*.nupkg') | Where-Object { $_.Name -notlike "UiPath.Curl.$Version.*" })
foreach ($package in $otherPackages) {
    Write-Check 'FAIL' $package.Name 'file' 'Compiled folder' 'a package of another version'
}

# --- The two binaries ---------------------------------------------------------
# The processorArchitecture of the manifest is ia64 for the x64 binary: this is
# how the recipe and the UiPath Driver have it.
$runtimePattern = '^(msvc|vcruntime|ucrtbase|api-ms-win-crt)'
foreach ($binary in @(@{ Arch = 'x64'; Processor = 'ia64' }, @{ Arch = 'x86'; Processor = 'x86' })) {
    $name = "libcurl_$($binary.Arch)"
    $file = "$name.dll"
    $path = Join-Path $CompiledDir $file
    if (-not (Test-Path $path -PathType Leaf)) { continue }

    # version
    $info = (Get-Item $path).VersionInfo
    $fileVersion = "$($info.FileMajorPart).$($info.FileMinorPart).$($info.FileBuildPart).$($info.FilePrivatePart)"
    Write-Check (Get-State ($fileVersion -eq $Version)) $file 'version' 'FileVersionInfo' $fileVersion
    try {
        $explorerVersion = Get-ExplorerFileVersion $path
        Write-Check (Get-State ($explorerVersion -eq $Version)) $file 'version' 'Explorer properties' $explorerVersion
    } catch {
        Write-Check 'SKIP' $file 'version' 'Explorer properties' "Explorer could not be asked: $($_.Exception.Message)"
    }

    # runtime
    foreach ($tool in @('dumpbin /imports', 'PE import table')) {
        if ($tool -eq 'dumpbin /imports') {
            if (-not $Dumpbin) { Write-Check 'SKIP' $file 'runtime' $tool 'dumpbin.exe was not found'; continue }
            $imports = @(& $Dumpbin /nologo /imports $path | Where-Object { $_ -match '^\s+\S+\.dll\s*$' } | ForEach-Object { $_.Trim() })
        } else {
            $imports = @(Get-PeImports $path)
        }
        $runtime = @($imports | Where-Object { $_ -match $runtimePattern })
        $text = "imports $($imports -join ', ')"
        if ($runtime.Count -gt 0) { $text = "linked on the C runtime ($($runtime -join ', ')), $text" }
        Write-Check (Get-State ($imports.Count -gt 0 -and $runtime.Count -eq 0)) $file 'runtime' $tool $text
    }

    # manifest
    $manifests = @([CurlManifestReader]::Read($path))
    $ids = @($manifests | ForEach-Object { $_.Split("`t", 2)[0] })
    $idsText = 'none'
    if ($ids.Count -gt 0) { $idsText = $ids -join ', ' }
    $single = $manifests.Count -eq 1 -and $ids[0] -eq '2'
    if ($manifests.Count -lt 1) {
        Write-Check 'FAIL' $file 'manifest' 'resource API' 'no RT_MANIFEST resource'
    } else {
        $result = Test-Manifest $manifests[0].Split("`t", 2)[1] $name $binary.Processor
        Write-Check (Get-State ($single -and $result.Ok)) $file 'manifest' 'resource API' "RT_MANIFEST resources with ID $idsText, $($result.Text)"
    }

    if (-not $Mt) {
        Write-Check 'SKIP' $file 'manifest' 'mt.exe' 'mt.exe was not found'
    } else {
        # mt.exe reads one resource by its ID: 2 must be there, and 1 and 3, the other IDs a manifest can have, must not.
        $extracted = @{}
        foreach ($id in 1, 2, 3) {
            $out = Join-Path ([IO.Path]::GetTempPath()) "curl-verify-$name-$id-$PID.manifest"
            & $Mt -nologo "-inputresource:$path;#$id" "-out:$out" *> $null
            if ($LASTEXITCODE -eq 0 -and (Test-Path $out)) { $extracted[$id] = Get-Content $out -Raw }
            Remove-Item $out -ErrorAction SilentlyContinue
        }
        $foundIds = @($extracted.Keys | Sort-Object)
        if (-not $extracted.ContainsKey(2)) {
            Write-Check 'FAIL' $file 'manifest' 'mt.exe' "no manifest with ID 2 (found with ID: $(if ($foundIds.Count) { $foundIds -join ', ' } else { 'none' }))"
        } else {
            $result = Test-Manifest $extracted[2] $name $binary.Processor
            Write-Check (Get-State ($foundIds.Count -eq 1 -and $result.Ok)) $file 'manifest' 'mt.exe' "manifests with ID $($foundIds -join ', ') of 1, 2, 3, $($result.Text)"
        }
    }

    foreach ($check in 'version', 'runtime', 'manifest') {
        if (-not $script:passedChecks["$file/$check"]) {
            Write-Check 'FAIL' $file $check 'all tools' 'the check did not pass with any tool'
        }
    }
}

Write-Output "dumpbin: $(if ($Dumpbin) { $Dumpbin } else { 'not found' })"

# --- The command of each tool, for the report -----------------------------------
# What a person can type to repeat a check by hand. <dll> is libcurl_x64.dll or
# libcurl_x86.dll, in the Compiled folder.
$dumpbinCommand = 'not run: dumpbin.exe was not found on this machine'
if ($Dumpbin) { $dumpbinCommand = "`"$Dumpbin`" /nologo /imports <dll>" }
$mtCommand = 'not run: mt.exe was not found on this machine'
if ($Mt) { $mtCommand = "`"$Mt`" -nologo `"-inputresource:<dll>;#2`" -out:<dll>.manifest   (and the same with #1 and #3, which must find no manifest)" }
Write-Output 'COMMAND: version [FileVersionInfo]: powershell -Command "(Get-Item <dll>).VersionInfo | Format-List FileMajorPart, FileMinorPart, FileBuildPart, FilePrivatePart"'
Write-Output "COMMAND: version [Explorer properties]: powershell -Command `"(New-Object -ComObject Shell.Application).Namespace('<full path of the Compiled folder>').ParseName('<dll>').ExtendedProperty('System.FileVersion')`"   (the value the Details tab of the file's Properties dialog shows as File version)"
Write-Output "COMMAND: runtime [dumpbin /imports]: $dumpbinCommand"
Write-Output 'COMMAND: runtime [PE import table]: no external command: verify-binaries.ps1 reads the import table and the delay-load import table from the bytes of <dll> (its function Get-PeImports)'
Write-Output 'COMMAND: manifest [resource API]: no external command: verify-binaries.ps1 lists the RT_MANIFEST resources of <dll> with the Windows functions LoadLibraryEx (as a data file), EnumResourceNames, FindResource and LoadResource (its class CurlManifestReader)'
Write-Output "COMMAND: manifest [mt.exe]: $mtCommand"

if ($script:failed) {
    Write-Output 'RESULT: FAILED'
    exit 1
}
Write-Output "RESULT: PASSED: the binaries in $CompiledDir are version $Version"
exit 0
