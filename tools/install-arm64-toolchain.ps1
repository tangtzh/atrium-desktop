<#
.SYNOPSIS
  Installs the MSVC ARM64 cross toolset into the Visual Studio installation.

.DESCRIPTION
  The Visual Studio installer can add "MSVC v143 - VS 2022 C++ ARM64 build tools",
  but on some machines its elevation pipe is refused and the install fails with
  E_FAIL (-2147467259). The packages themselves live on the public Visual Studio
  CDN, so they can be fetched and unpacked directly into the VS installation:

    bin/Hostx64/arm64/   the cross compiler (cl, c1xx, link, lib, cvtres, ...)
    lib/arm64/           the ARM64 target libraries (libcmt, libcpmt, ...)

  The VSIX archives are plain zips whose "Contents" folder maps onto the
  installation root, so unzipping them into the right place is enough.

  Nothing is downloaded when the toolset is already present.

.PARAMETER InstallPath
  The Visual Studio installation to add the toolset to. Defaults to the newest
  Community/Professional/Enterprise installation that vswhere reports.

.PARAMETER OfflineSource
  A folder that already holds the downloaded VSIX files; nothing is fetched
  then. The expected file names are listed in $PackageUrls below.

.PARAMETER Force
  Reinstall even when the toolset is already there.
#>
param(
    [string]$InstallPath = '',
    [string]$OfflineSource = '',
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

function Find-VsInstall {
    param([string]$Hint)
    if ($Hint) {
        if (!(Test-Path -LiteralPath (Join-Path $Hint 'VC\Tools\MSVC'))) { throw "Not a Visual Studio installation: $Hint" }
        return (Resolve-Path -LiteralPath $Hint).Path
    }
    $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    if (Test-Path $vswhere) {
        $vs = & $vswhere -latest -products * -property installationPath 2>$null
        if ($vs) { return $vs }
    }
    $base = Join-Path $env:ProgramFiles 'Microsoft Visual Studio\2022'
    if (Test-Path -LiteralPath $base) {
        $dir = Get-ChildItem -LiteralPath $base -Directory | Select-Object -First 1
        if ($dir) { return $dir.FullName }
    }
    throw 'No Visual Studio installation was found.'
}

# The packages that make up the ARM64 toolset, with the VSIX file name each one
# is published under. The list is taken from the Visual Studio channel manifest
# (https://aka.ms/vs/17/release/channel -> VisualStudio.vsman).
# Each download URL is long; it is built from parts so that no line runs past
# the length the linter allows.
$VsixCdn = 'https://download.visualstudio.microsoft.com/download/pr'
function New-VsixUrl {
    param([string] $Path, [string] $File)
    return "$VsixCdn/$Path/$File"
}
$PackageUrls = @(
    @{ Name = 'Microsoft.VC.14.44.17.14.Tools.HostX64.TargetARM64.base.vsix'
       Url  = New-VsixUrl '68398668-2749-47a9-a7be-0f777acfa4bf' `
        '471d30fd528753f375b233749648bda09078f79722d48b411279014b71bb7910' `
        'Microsoft.VC.14.44.17.14.Tools.HostX64.TargetARM64.base.vsix'
       Note = 'bin/Hostx64/arm64 (the cross compiler)' }
    @{ Name = 'Microsoft.VC.14.44.17.14.CLI.ARM64.base.vsix'
       Url  = New-VsixUrl 'd2fa077f-a814-4fb2-b903-1fca7658d17e' `
        '3fded59247de0b108ec846fdd975e219a29aa27d924b1828a31bf1b5ec8fa84c' `
        'Microsoft.VC.14.44.17.14.CLI.ARM64.base.vsix'
       Note = 'lib/arm64 (ucrt static libraries)' }
    @{ Name = 'Microsoft.VC.14.44.17.14.CRT.ARM64.Desktop.base.vsix'
       Url  = New-VsixUrl '67cf767c-5e71-47c2-a54a-cd5631e28942' `
        'ba1aeca6d6470d2b3b318ec7bffb3e61f9a736cfb76d8a7d18e004a8e7c26651' `
        'Microsoft.VC.14.44.17.14.CRT.ARM64.Desktop.base.vsix'
       Note = 'lib/arm64 (release CRT and C++ runtime)' }
    @{ Name = 'Microsoft.VC.14.44.17.14.CRT.ARM64.Desktop.debug.base.vsix'
       Url  = New-VsixUrl '67cf767c-5e71-47c2-a54a-cd5631e28942' `
        '317e00c77dc51611fd7bec279b1ef67790bc73df8fe5bbc19432213b84d5e7ee' `
        'Microsoft.VC.14.44.17.14.CRT.ARM64.Desktop.debug.base.vsix'
       Note = 'lib/arm64 (debug CRT and C++ runtime)' }
    @{ Name = 'Microsoft.VC.14.44.17.14.CRT.Redist.ARM64.base.vsix'
       Url  = New-VsixUrl '45d3b8dd-bced-4b37-9974-142f748d710c' `
        'fc8f37250188509818258582758a3b704810c77b6d25845486d583ea99d9aa1f' `
        'Microsoft.VC.14.44.17.14.CRT.Redist.ARM64.base.vsix'
       Note = 'the ARM64 redistributable DLLs' }
)

$vs = Find-VsInstall -Hint $InstallPath
Write-Host "Visual Studio: $vs"

$msvcRoot = Join-Path $vs 'VC\Tools\MSVC'
$toolset = Get-ChildItem -LiteralPath $msvcRoot -Directory -ErrorAction SilentlyContinue |
    Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'bin\Hostx64\arm64\cl.exe') } |
    Sort-Object Name -Descending | Select-Object -First 1

if ($toolset -and -not $Force) {
    Write-Host "The ARM64 toolset is already installed ($($toolset.Name))."
    exit 0
}
if (-not $toolset) {
    # The toolset version has to match the one that is installed (14.44.x).
    $toolset = Get-ChildItem -LiteralPath $msvcRoot -Directory -ErrorAction SilentlyContinue |
        Sort-Object Name -Descending | Select-Object -First 1
    if (-not $toolset) { throw "No MSVC toolset found under $msvcRoot." }
}
Write-Host "MSVC toolset: $($toolset.FullName)"

$work = Join-Path $env:TEMP ("atrium-arm64-toolset-" + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $work | Out-Null
try {
    foreach ($pkg in $PackageUrls) {
        $vsix = Join-Path $work $pkg.Name
        if ($OfflineSource) {
            $from = Join-Path $OfflineSource $pkg.Name
            if (!(Test-Path -LiteralPath $from)) { throw "Missing offline package: $from" }
            Copy-Item -LiteralPath $from -Destination $vsix -Force
        } elseif (!(Test-Path -LiteralPath $vsix)) {
            Write-Host "Downloading $($pkg.Name) - $($pkg.Note)"
            $client = New-Object System.Net.WebClient
            $ok = $false
            for ($i = 1; $i -le 5 -and -not $ok; $i++) {
                try { $client.DownloadFile($pkg.Url, $vsix); $ok = $true }
                catch { Write-Host "  attempt $i failed: $($_.Exception.Message)"; Start-Sleep 3 }
            }
            if (-not $ok) { throw "Could not download $($pkg.Name)" }
        }

        $zip = Join-Path $work ($pkg.Name + '.zip')
        Copy-Item -LiteralPath $vsix -Destination $zip -Force
        $unpack = Join-Path $work ([IO.Path]::GetFileNameWithoutExtension($pkg.Name))
        if (Test-Path -LiteralPath $unpack) { Remove-Item -LiteralPath $unpack -Recurse -Force }
        Expand-Archive -LiteralPath $zip -DestinationPath $unpack -Force
        $contents = Join-Path $unpack 'Contents'
        if (!(Test-Path -LiteralPath $contents)) { throw "Unexpected VSIX layout in $($pkg.Name)" }

        Copy-Item -Path (Join-Path $contents '*') -Destination $vs -Recurse -Force
        Write-Host "  installed $($pkg.Name)"
    }

    # The compiler needs the language resources; they live in a per-architecture
    # folder and are shared between the architectures.
    $arm64Bin = Join-Path $toolset.FullName 'bin\Hostx64\arm64'
    $x64Bin = Join-Path $toolset.FullName 'bin\Hostx64\x64'
    foreach ($locale in (Get-ChildItem -LiteralPath $x64Bin -Directory -ErrorAction SilentlyContinue)) {
        $target = Join-Path $arm64Bin $locale.Name
        if (!(Test-Path -LiteralPath $target)) {
            Copy-Item -LiteralPath $locale.FullName -Destination $target -Recurse -Force
        }
    }
    Write-Host '  installed the language resources'

    # oldnames.lib only holds forwarders and is architecture independent.
    $oldnames = Join-Path $toolset.FullName 'lib\x64\oldnames.lib'
    if (Test-Path -LiteralPath $oldnames) {
        New-Item -ItemType Directory -Force -Path (Join-Path $toolset.FullName 'lib\arm64') | Out-Null
        Copy-Item -LiteralPath $oldnames -Destination (Join-Path $toolset.FullName 'lib\arm64\oldnames.lib') -Force
    }

    # The dynamic CRT import libraries are missing from the CRT package; they can
    # be rebuilt from the redistributable DLLs with lib.exe.
    $redist = Join-Path $toolset.FullName '..\..\..\Redist\MSVC'
    $dllDir = Get-ChildItem -LiteralPath $redist -Directory -ErrorAction SilentlyContinue |
        Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'arm64\Microsoft.VC143.CRT') } |
        Sort-Object Name -Descending | Select-Object -First 1
    if ($dllDir) {
        $dllPath = Join-Path $dllDir.FullName 'arm64\Microsoft.VC143.CRT'
        $lib = Join-Path $arm64Bin 'lib.exe'
        $dump = Join-Path $arm64Bin 'dumpbin.exe'
        # lib.exe cannot read a .def whose path contains spaces, so the work
        # happens in a directory without spaces.
        $defWork = Join-Path $env:TEMP 'atrium-arm64-defs'
        New-Item -ItemType Directory -Force -Path $defWork | Out-Null
        Copy-Item -Path (Join-Path $dllPath '*.dll') -Destination $defWork -Force
        $map = @{
            'vcruntime'           = 'vcruntime140.dll'
            'vcruntime140_1'      = 'vcruntime140_1.dll'
            'vcruntime140_threads'= 'vcruntime140_threads.dll'
            'msvcp140'            = 'msvcp140.dll'
            'msvcp140_1'          = 'msvcp140_1.dll'
            'msvcp140_2'          = 'msvcp140_2.dll'
            'concrt140'           = 'concrt140.dll'
        }
        $arm64Lib = Join-Path $toolset.FullName 'lib\arm64'
        New-Item -ItemType Directory -Force -Path $arm64Lib | Out-Null
        foreach ($name in $map.Keys) {
            $dll = Join-Path $defWork $map[$name]
            if (!(Test-Path -LiteralPath $dll)) { continue }
            $exports = & $dump /exports $dll 2>&1 | ForEach-Object { $_.ToString() } |
                Where-Object { $_ -match '^\s+\d+\s+\d+\s+[0-9A-F]{8}\s+(\S+)\s*$' } |
                ForEach-Object { $Matches[1] }
            if (!$exports) { continue }
            $def = Join-Path $defWork "$name.def"
            (@('EXPORTS') + $exports) | Set-Content -LiteralPath $def -Encoding ASCII
            $out = Join-Path $defWork "$name.lib"
            & $lib /nologo /def:"$def" /machine:ARM64 /out:"$out" | Out-Null
            if (Test-Path -LiteralPath $out) {
                Copy-Item -LiteralPath $out -Destination (Join-Path $arm64Lib "$name.lib") -Force
                Write-Host "  built $name.lib ($($exports.Count) exports)"
            }
        }
    }

    $cl = Join-Path $toolset.FullName 'bin\Hostx64\arm64\cl.exe'
    if (!(Test-Path -LiteralPath $cl)) { throw "The ARM64 compiler is still missing at $cl" }
    Write-Host "The ARM64 toolset is ready: $cl"
}
finally {
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
