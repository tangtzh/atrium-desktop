param(
    [Parameter(Mandatory = $true)][string]$DistPath,
    [Parameter(Mandatory = $true)][string]$Version
)
$ErrorActionPreference = 'Stop'
$distFull = [IO.Path]::GetFullPath($DistPath).TrimEnd('\')
$sha = [System.Security.Cryptography.SHA256]::Create()
try {
    $relPaths = [System.Collections.Generic.List[string]]::new()
    foreach ($file in @(Get-ChildItem -LiteralPath $distFull -Recurse -File -Force)) {
        $rel = $file.FullName.Substring($distFull.Length + 1).Replace('/', '\')
        if ($rel -ieq 'package-manifest.json' -or $rel -ieq 'development.txt') { continue }
        $relPaths.Add($rel)
    }
    $relPaths.Sort([StringComparer]::OrdinalIgnoreCase)
    $entries = [System.Collections.Generic.List[object]]::new()
    foreach ($rel in $relPaths) {
        $stream = [IO.File]::OpenRead((Join-Path $distFull $rel))
        try {
            $hash = [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-', '').ToLowerInvariant()
        } finally { $stream.Dispose() }
        $entries.Add([ordered]@{ path = $rel; sha256 = $hash })
    }
} finally { $sha.Dispose() }
$json = ([ordered]@{ schema = 1; version = $Version; files = $entries } | ConvertTo-Json -Depth 4) -replace "`r`n", "`n"
[IO.File]::WriteAllText((Join-Path $distFull 'package-manifest.json'), $json + "`n", (New-Object System.Text.UTF8Encoding $false))
Write-Output "manifest: $($entries.Count) files"
