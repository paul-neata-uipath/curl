# Verifies the curl binaries built into the Compiled folder (step 10 of the
# build recipe), for libcurl_x64.dll and libcurl_x86.dll:
#   - the Compiled folder has the files that must be committed
#   - the version from the file properties is the expected one
#   - the binary is not linked on the C runtime (MSVCR, VCRUNTIME, UCRT)
#   - it has a single RT_MANIFEST resource, with ID 2, holding the correct
#     side-by-side manifest
#
# Usage (Windows PowerShell 5.1 or newer):
#   powershell -NoProfile -ExecutionPolicy Bypass -File verify-binaries.ps1 -CompiledDir Compiled -Version 8.23.0.1
#
# Prints a PASS or FAIL line for each check, the dumpbin.exe it used, and a
# final line that starts with RESULT:. Exit code: 0 passed, 1 failed, 2 error.

param(
    [Parameter(Mandatory = $true)][string]$CompiledDir,
    [Parameter(Mandatory = $true)][string]$Version,
    # Found with vswhere when it is not given.
    [string]$Dumpbin
)

$ErrorActionPreference = 'Stop'
$script:failed = $false

function Write-Check([bool]$ok, [string]$text) {
    if ($ok) {
        Write-Output "PASS: $text"
    } else {
        Write-Output "FAIL: $text"
        $script:failed = $true
    }
}

function Stop-WithError([string]$text) {
    Write-Output "RESULT: ERROR: $text"
    exit 2
}

# The dumpbin.exe of the newest Visual Studio. The v143 toolset (14.4x), the one
# curl is built with, is preferred over a newer one.
function Find-Dumpbin {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (-not (Test-Path $vswhere)) { return $null }
    $vsPath = & $vswhere -latest -prerelease -products '*' -property installationPath | Select-Object -First 1
    if (-not $vsPath) { return $null }
    $found = @(Get-ChildItem (Join-Path $vsPath 'VC\Tools\MSVC\*\bin\Hostx64\x86\dumpbin.exe') -ErrorAction SilentlyContinue |
        Sort-Object { [version]$_.Directory.Parent.Parent.Parent.Name })
    if ($found.Count -eq 0) { return $null }
    $v143 = @($found | Where-Object { $_.FullName -match '\\MSVC\\14\.4\d\.' })
    if ($v143.Count -gt 0) { return $v143[-1].FullName }
    return $found[-1].FullName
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
$CompiledDir = (Resolve-Path $CompiledDir).Path

if (-not $Dumpbin) { $Dumpbin = Find-Dumpbin }
if (-not $Dumpbin -or -not (Test-Path $Dumpbin)) { Stop-WithError 'dumpbin.exe was not found: pass it with -Dumpbin' }
Write-Output "dumpbin: $Dumpbin"

# --- The files that must be committed ----------------------------------------
$expectedFiles = @(
    "UiPath.Curl.$Version.nupkg", "UiPath.Curl.$Version.symbols.nupkg", 'curl.targets', 'curl\curl.h',
    'libcurl_x64.dll', 'libcurl_x64.lib', 'libcurl_x64.pdb',
    'libcurl_x86.dll', 'libcurl_x86.lib', 'libcurl_x86.pdb'
)
foreach ($file in $expectedFiles) {
    Write-Check (Test-Path (Join-Path $CompiledDir $file) -PathType Leaf) "Compiled has $file"
}
$otherPackages = @(Get-ChildItem (Join-Path $CompiledDir '*.nupkg') | Where-Object { $_.Name -notlike "UiPath.Curl.$Version.*" })
Write-Check ($otherPackages.Count -eq 0) "Compiled has no package of another version$(if ($otherPackages.Count) { ': ' + ($otherPackages.Name -join ', ') })"

# --- The two binaries ---------------------------------------------------------
# The processorArchitecture of the manifest is ia64 for the x64 binary: this is
# how the recipe and the UiPath Driver have it.
foreach ($binary in @(@{ Arch = 'x64'; Processor = 'ia64' }, @{ Arch = 'x86'; Processor = 'x86' })) {
    $name = "libcurl_$($binary.Arch)"
    $path = Join-Path $CompiledDir "$name.dll"
    if (-not (Test-Path $path -PathType Leaf)) { continue }

    $info = (Get-Item $path).VersionInfo
    $fileVersion = "$($info.FileMajorPart).$($info.FileMinorPart).$($info.FileBuildPart).$($info.FilePrivatePart)"
    Write-Check ($fileVersion -eq $Version) "$name.dll: file version is $fileVersion"

    $imports = @(& $Dumpbin /nologo /imports $path | Where-Object { $_ -match '^\s+\S+\.dll\s*$' } | ForEach-Object { $_.Trim() })
    $runtime = @($imports | Where-Object { $_ -match '^(msvc|vcruntime|ucrtbase|api-ms-win-crt)' })
    Write-Check ($imports.Count -gt 0 -and $runtime.Count -eq 0) "$name.dll: not linked on the C runtime, imports $($imports -join ', ')"

    $manifests = @([CurlManifestReader]::Read($path))
    $ids = @($manifests | ForEach-Object { $_.Split("`t", 2)[0] })
    Write-Check ($manifests.Count -eq 1 -and $ids[0] -eq '2') "$name.dll: a single RT_MANIFEST resource, with ID 2 (found: $(if ($ids.Count) { $ids -join ', ' } else { 'none' }))"
    if ($manifests.Count -lt 1) { continue }

    $xmlText = $manifests[0].Split("`t", 2)[1]
    try {
        $manifest = [xml]$xmlText
        $identity = $manifest.assembly.assemblyIdentity
        Write-Check ($identity.name -eq $name) "$name.dll: manifest name is $($identity.name)"
        Write-Check ($identity.version -eq $Version) "$name.dll: manifest version is $($identity.version)"
        Write-Check ($identity.processorArchitecture -eq $binary.Processor) "$name.dll: manifest processorArchitecture is $($identity.processorArchitecture)"
        Write-Check ($manifest.assembly.file.name -eq "$name.dll") "$name.dll: manifest file name is $($manifest.assembly.file.name)"
    } catch {
        Write-Check $false "$name.dll: the manifest is not valid XML: $xmlText"
    }
}

if ($script:failed) {
    Write-Output 'RESULT: FAILED'
    exit 1
}
Write-Output "RESULT: PASSED: the binaries in $CompiledDir are version $Version"
exit 0
