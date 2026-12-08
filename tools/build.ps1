<#
.SYNOPSIS
  Builds Atrium and assembles a portable folder: dist/Atrium/.

.DESCRIPTION
  native (CMake, MSVC) -> settings (dotnet publish, self-contained WinUI 3) -> dist.
  Layout:
    dist/Atrium/Atrium.exe
    dist/Atrium/Settings/Fonts/ (MiSans, D40; the core reads it from there)
    dist/Atrium/Settings/Atrium.Settings.exe (+ runtime)
  -Zip also writes dist/Atrium-<version>-<win-x64|win-arm64>.zip; -Tests also builds the native tests (ctest).
  -Ninja builds the native core with Ninja (exporting compile_commands.json).
  -Arch arm64 cross-compiles the native core and publishes the self-contained settings app for Windows ARM64.
  -NoPackage builds only the native targets and skips settings publish and dist/ packaging.
#>
param(
    [string]$Configuration = "Release",
    [ValidateSet('x64', 'arm64')][string]$Arch = 'x64',
    [switch]$Zip,
    [switch]$Development,
    [switch]$Tests,
    [switch]$Ninja,
    [switch]$NoPackage
)
$ErrorActionPreference = "Stop"
if ($Zip -and $NoPackage) { throw 'build: -Zip cannot be combined with -NoPackage' }

# The ARM64 cross toolchain: an x64 host compiler that targets ARM64, with the
# ARM64 target libraries. The Visual Studio installer normally registers it
# (vcvarsall.bat "x64_arm64"); these helpers also work when the files are in
# place but the installer does not know about them.
function Get-Arm64Toolchain {
    $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    $vsRoots = @()
    if (Test-Path $vswhere) { $vsRoots += (& $vswhere -latest -products * -property installationPath 2>$null) }
    $vsRoots += (Get-ChildItem -LiteralPath "${env:ProgramFiles}\Microsoft Visual Studio\2022" -Directory -ErrorAction SilentlyContinue |
        Select-Object -ExpandProperty FullName)

    $msvc = $null
    foreach ($root in ($vsRoots | Where-Object { $_ } | Select-Object -Unique)) {
        $candidate = Get-ChildItem -LiteralPath (Join-Path $root 'VC\Tools\MSVC') -Directory -ErrorAction SilentlyContinue |
            Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'bin\Hostx64\arm64\cl.exe') } |
            Sort-Object Name -Descending | Select-Object -First 1
        if ($candidate) { $msvc = $candidate.FullName; break }
    }
    if (-not $msvc) { return $null }

    # The Windows SDK that carries the ARM64 import libraries.
    $sdkRoot = if ($env:WindowsSdkDir) { $env:WindowsSdkDir } else { "${env:ProgramFiles(x86)}\Windows Kits\10" }
    $sdk = Get-ChildItem -LiteralPath (Join-Path $sdkRoot 'Lib') -Directory -ErrorAction SilentlyContinue |
        Where-Object { (Test-Path -LiteralPath (Join-Path $_.FullName 'um\arm64')) -and
                       (Test-Path -LiteralPath (Join-Path $sdkRoot "Include\$($_.Name)\um\windows.h")) } |
        Sort-Object Name -Descending | Select-Object -First 1
    if (-not $sdk) { return $null }

    return [pscustomobject]@{
        Msvc   = $msvc
        SdkRoot = $sdkRoot
        Sdk    = $sdk.Name
    }
}

function Set-Arm64Environment {
    param([Parameter(Mandatory = $true)]$Toolchain)
    $inc = @(
        (Join-Path $Toolchain.Msvc 'include')
        (Join-Path $Toolchain.SdkRoot "Include\$($Toolchain.Sdk)\um")
        (Join-Path $Toolchain.SdkRoot "Include\$($Toolchain.Sdk)\shared")
        (Join-Path $Toolchain.SdkRoot "Include\$($Toolchain.Sdk)\winrt")
        (Join-Path $Toolchain.SdkRoot "Include\$($Toolchain.Sdk)\cppwinrt")
        (Join-Path $Toolchain.SdkRoot "Include\$($Toolchain.Sdk)\ucrt")
    )
    $lib = @(
        (Join-Path $Toolchain.Msvc 'lib\arm64')
        (Join-Path $Toolchain.SdkRoot "Lib\$($Toolchain.Sdk)\um\arm64")
        (Join-Path $Toolchain.SdkRoot "Lib\$($Toolchain.Sdk)\ucrt\arm64")
    )
    $env:INCLUDE = $inc -join ';'
    $env:LIB = $lib -join ';'
    $env:LIBPATH = $env:LIB
    $env:WindowsSdkDir = $Toolchain.SdkRoot
    $env:WindowsSDKVersion = $Toolchain.Sdk
    $env:WindowsSdkVerBinPath = Join-Path $Toolchain.SdkRoot "bin\$($Toolchain.Sdk)"
    # The resource compiler and mt.exe run on the host and emit ARM64 objects.
    $arm64Bin = Join-Path $Toolchain.Msvc 'bin\Hostx64\arm64'
    $env:PATH = "$arm64Bin;$($env:PATH)"
    $env:CMAKE_MT = Join-Path $arm64Bin 'mt.exe'
}

$root = Split-Path -Parent $PSScriptRoot

# The settings app is published with the .NET SDK that global.json pins. When the
# machine only has a different SDK, a matching one next to the repository is used.
function Get-DotnetSdk {
    $required = $null
    $globalJson = Join-Path $root 'global.json'
    if (Test-Path -LiteralPath $globalJson) {
        try { $required = (Get-Content -LiteralPath $globalJson -Raw | ConvertFrom-Json).sdk.version } catch { }
    }

    $candidates = @()
    $onPath = Get-Command dotnet -ErrorAction SilentlyContinue
    if ($onPath) { $candidates += (Split-Path -Parent $onPath.Source) }
    # A matching SDK placed next to the repository (tools/dotnet-sdk-10).
    $parent = Split-Path -Parent $root
    $candidates += (Join-Path $parent 'tools\dotnet-sdk-10')
    $candidates += (Join-Path (Split-Path -Parent $parent) 'tools\dotnet-sdk-10')

    foreach ($dir in ($candidates | Select-Object -Unique)) {
        $exe = Join-Path $dir 'dotnet.exe'
        if (-not (Test-Path -LiteralPath $exe)) { continue }
        if (-not $required) { return $exe }
        $found = & $exe --list-sdks 2>$null | Where-Object { $_ -match "^$([regex]::Escape($required))\s" }
        if ($found) { return $exe }
    }
    return $null
}
$rid = if ($Arch -eq 'arm64') { 'win-arm64' } else { 'win-x64' }
$distRel = if ($Arch -eq 'arm64') { if ($Development) { "dist/Development/$rid/Atrium" } else { "dist/$rid/Atrium" } }
           else { if ($Development) { "dist/Development/Atrium" } else { "dist/Atrium" } }
$dist = Join-Path $root $distRel
$buildDirectory = if ($Development) { "native/build/$rid-development" } else { "native/build/$rid" }
$developmentFlag = if ($Development) { 'ON' } else { 'OFF' }
$testsFlag = if ($Tests) { 'ON' } else { 'OFF' }

Push-Location $root
try {
    if ($Ninja) {
        $clTarget = if ($Arch -eq 'arm64') { 'arm64' } else { 'x64' }
        $clPattern = '[\\/]' + $clTarget + '[\\/]cl\.exe$'
        $cl = Get-Command cl.exe -ErrorAction SilentlyContinue
        if (-not ($cl -and $cl.Source -match $clPattern)) {
            $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
            $vs = if (Test-Path $vswhere) { & $vswhere -latest -products * -property installationPath 2>$null } else { $null }
            if ($Arch -eq 'arm64') {
                # The ARM64 target needs its own include/lib paths; vcvarsall only
                # knows about them once the ARM64 toolset is registered with VS.
                $arm64 = Get-Arm64Toolchain
                if (-not $arm64) {
                    throw ('build: the ARM64 toolset was not found. Install "MSVC v143 - VS 2022 C++ ARM64 ' +
                           'build tools" (Microsoft.VisualStudio.Component.VC.Tools.ARM64).')
                }
                Set-Arm64Environment $arm64
            } else {
                $vcvars = if ($vs) { Join-Path $vs 'VC\Auxiliary\Build\vcvars64.bat' } else { $null }
                $vcvarsArgs = ''
            }
            if ($Arch -eq 'x64') {
                if (-not $vcvars -or -not (Test-Path $vcvars)) {
                    throw "build: $clTarget cl.exe not on PATH and Visual Studio vcvars64.bat not found"
                }
                $envLines = & cmd /c "`"$vcvars`" $vcvarsArgs >nul && set"
                if ($LASTEXITCODE) { throw "build: vcvars64.bat failed (exit $LASTEXITCODE)" }
                foreach ($line in $envLines) {
                    if ($line -match '^([^=]+)=(.*)$') { [Environment]::SetEnvironmentVariable($Matches[1], $Matches[2]) }
                }
                $cl = Get-Command cl.exe -ErrorAction SilentlyContinue
                if (-not ($cl -and $cl.Source -match $clPattern)) {
                    throw "build: $clTarget cl.exe not found after loading vcvars64.bat"
                }
            }
        }
    }
    $cachePath = Join-Path $buildDirectory 'CMakeCache.txt'
    if (Test-Path -LiteralPath $cachePath -PathType Leaf) {
        $genLine = Select-String -LiteralPath $cachePath -Pattern '^CMAKE_GENERATOR:INTERNAL=(.+)$' | Select-Object -First 1
        $cachedGen = if ($genLine) { $genLine.Matches[0].Groups[1].Value.Trim() } else { '' }
        if ($cachedGen -and (($Ninja -and $cachedGen -ne 'Ninja') -or (-not $Ninja -and $cachedGen -notlike 'Visual Studio *'))) {
            Write-Host "Cleaning $buildDirectory (generator changed: $cachedGen)"
            Remove-Item -LiteralPath $buildDirectory -Recurse -Force
        }
    }
    $configurePreset = if ($Ninja) { "win-$Arch-ninja" } else { "win-$Arch" }
    if ($Ninja) {
        cmake --preset $configurePreset -S native -B $buildDirectory "-DCMAKE_BUILD_TYPE=$Configuration" `
            "-DATRIUM_DEVELOPMENT=$developmentFlag" "-DATRIUM_BUILD_TESTS=$testsFlag"
        if ($LASTEXITCODE) { throw "cmake configure failed" }
        cmake --build $buildDirectory
        if ($LASTEXITCODE) { throw "native build failed" }
    } else {
        cmake --preset $configurePreset -S native -B $buildDirectory `
            "-DATRIUM_DEVELOPMENT=$developmentFlag" "-DATRIUM_BUILD_TESTS=$testsFlag"
        if ($LASTEXITCODE) { throw "cmake configure failed" }
        cmake --build $buildDirectory --config $Configuration
        if ($LASTEXITCODE) { throw "native build failed" }
    }

    if ($NoPackage) {
        Write-Host "native build ready: $buildDirectory"
        return
    }

    if (Test-Path $dist) {
        # A running Atrium (or its settings window) locks files: stop before deleting anything.
        $full = (Resolve-Path $dist).Path
        $expected = [IO.Path]::GetFullPath((Join-Path $root $distRel))
        if (![string]::Equals($full, $expected, [StringComparison]::OrdinalIgnoreCase)) { throw 'Unexpected distribution path' }
        $busy = @(Get-Process -ErrorAction SilentlyContinue |
            Where-Object { $_.Path -and $_.Path.StartsWith($full + '\', [StringComparison]::OrdinalIgnoreCase) })
        if ($busy) { throw "dist/Atrium is in use by $(($busy | ForEach-Object { "$($_.Name) ($($_.Id))" }) -join ', '); close it first" }
        Remove-Item -Recurse -Force $dist
    }
    New-Item -ItemType Directory -Force $dist | Out-Null
    Copy-Item (Join-Path $root "locales") $dist -Recurse
    $developmentBuild = $Development.IsPresent.ToString().ToLowerInvariant()
    $dotnet = Get-DotnetSdk
    if (-not $dotnet) {
        throw 'build: no .NET SDK matching global.json was found. Install it, or place one in tools/dotnet-sdk-10.'
    }
    & $dotnet publish settings/Atrium.Settings/Atrium.Settings.csproj -c $Configuration -r $rid --self-contained true `
        -p:AtriumDevelopment=$developmentBuild -o (Join-Path $dist "Settings")
    if ($LASTEXITCODE) { throw "settings publish failed" }

    $exe = if ($Ninja) { Join-Path $buildDirectory 'Atrium.exe' } else { Join-Path "$buildDirectory/$Configuration" 'Atrium.exe' }
    Copy-Item $exe $dist
    if ($Development) {
        Set-Content -LiteralPath (Join-Path $dist 'development.txt') -Value 'Development distribution: does not register or change Windows startup.'
    }
    Copy-Item (Join-Path $PSScriptRoot "Uninstall.ps1") $dist
    Copy-Item LICENSE $dist
    $version = (Select-String -Path native/CMakeLists.txt -Pattern 'VERSION (\d+\.\d+\.\d+)').Matches[0].Groups[1].Value
    $distFull = [IO.Path]::GetFullPath($dist).TrimEnd('\')
    $manifestEntries = [System.Collections.Generic.List[object]]::new()
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $relPaths = [System.Collections.Generic.List[string]]::new()
        foreach ($file in @(Get-ChildItem -LiteralPath $distFull -Recurse -File -Force)) {
            $rel = $file.FullName.Substring($distFull.Length + 1).Replace('/', '\')
            if ($rel -ieq 'package-manifest.json' -or $rel -ieq 'development.txt') { continue }
            $relPaths.Add($rel)
        }
        $relPaths.Sort([StringComparer]::OrdinalIgnoreCase)
        foreach ($rel in $relPaths) {
            $stream = [IO.File]::OpenRead((Join-Path $distFull $rel))
            try {
                $hash = [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-', '').ToLowerInvariant()
            } finally {
                $stream.Dispose()
            }
            $manifestEntries.Add([ordered]@{ path = $rel; sha256 = $hash })
        }
    } finally {
        $sha.Dispose()
    }
    $manifestJson = ([ordered]@{ schema = 1; version = $version; files = $manifestEntries } | ConvertTo-Json -Depth 4) -replace "`r`n", "`n"
    [IO.File]::WriteAllText((Join-Path $distFull 'package-manifest.json'), $manifestJson + "`n", (New-Object System.Text.UTF8Encoding $false))

    if ($Zip) {
        $zipPath = if ($Development) { Join-Path $root "dist/Development/Atrium-$version-development-$rid.zip" }
                   else { Join-Path $root "dist/Atrium-$version-$rid.zip" }
        if (Test-Path $zipPath) { Remove-Item $zipPath }
        Compress-Archive -Path $dist -DestinationPath $zipPath
        Write-Host "wrote $zipPath"
    }
    Write-Host "dist ready: $dist"
}
finally {
    Pop-Location
}
