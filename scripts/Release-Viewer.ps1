[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$ArmaPath,
    [string]$OutputDirectory,
    [string]$Hemtt = 'hemtt',
    [string]$Node = 'node'
)
$ErrorActionPreference = 'Stop'
$repository = (Get-Item -LiteralPath (Join-Path $PSScriptRoot '..')).FullName
if (!$OutputDirectory) { $OutputDirectory = Join-Path $repository 'releases' }
$output = [IO.Path]::GetFullPath($OutputDirectory)
if (!(Test-Path -LiteralPath (Join-Path $ArmaPath 'Heli\Addons\cargoposes_f_heli.pbo') -PathType Leaf) -and
    !(Test-Path -LiteralPath (Join-Path $ArmaPath 'Heli\addons\cargoposes_f_heli.pbo') -PathType Leaf)) {
    throw 'Select the Arma 3 installation that contains Heli/Addons/cargoposes_f_heli.pbo.'
}
# The PBO bytes must not depend on the commit. HEMTT adds a `git` property when
# it finds a repository, so the build runs from an export with no .git.
$temp = Join-Path ([IO.Path]::GetTempPath()) ('drewski-release-'+[guid]::NewGuid().ToString('N'))
$source = Join-Path $temp 'source'
$zip = Join-Path $temp 'source.zip'
try {
    [void][IO.Directory]::CreateDirectory($temp)
    & git -C $repository archive --format=zip -o $zip HEAD
    if ($LASTEXITCODE -ne 0) { throw 'git archive failed.' }
    Expand-Archive -LiteralPath $zip -DestinationPath $source -Force
    if (Test-Path -LiteralPath (Join-Path $source '.git')) { throw 'The export must not contain .git.' }
    Push-Location $source
    try {
        & $Node viewer/generate-hemtt.cjs $ArmaPath
        if ($LASTEXITCODE -ne 0) { throw 'The viewer generator failed.' }
        & $Hemtt check -p -e
        if ($LASTEXITCODE -ne 0) { throw 'hemtt check failed.' }
        & $Hemtt release --no-sign --no-bin
        if ($LASTEXITCODE -ne 0) { throw 'hemtt release failed.' }
    } finally {
        Pop-Location
    }
    $release = Join-Path $source '.hemttout\release'
    $manifest = @()
    foreach ($pbo in (Get-ChildItem -LiteralPath (Join-Path $release 'addons') -File -Filter '*.pbo' | Sort-Object Name)) {
        $manifest += [pscustomobject]@{
            path = 'addons/'+$pbo.Name
            sha256 = (Get-FileHash -LiteralPath $pbo.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
        }
    }
    if ($manifest.Count -ne 3) { throw "Expected three addon PBOs, found $($manifest.Count)." }
    $manifest += [pscustomobject]@{
        path = 'mod.cpp'
        sha256 = (Get-FileHash -LiteralPath (Join-Path $release 'mod.cpp') -Algorithm SHA256).Hash.ToLowerInvariant()
    }
    $json = ($manifest | ConvertTo-Json -Depth 3)+[Environment]::NewLine
    $manifestPath = Join-Path $repository 'scripts\viewer-hashes.json'
    [IO.File]::WriteAllText($manifestPath,$json)
    $archive = Get-ChildItem -LiteralPath (Join-Path $source 'releases') -File -Filter '*.zip' |
        Where-Object { $_.Name -notlike '*-latest.zip' } | Select-Object -First 1
    if (!$archive) { throw 'hemtt release produced no ZIP.' }
    [void][IO.Directory]::CreateDirectory($output)
    $zipTarget = Join-Path $output $archive.Name
    [IO.File]::Copy($archive.FullName,$zipTarget,$true)
    [IO.File]::Copy($manifestPath,(Join-Path $output 'viewer-hashes.json'),$true)
    foreach ($row in $manifest) { Write-Output "$($row.sha256)  $($row.path)" }
    Write-Output ''
    Write-Output "Manifest: $manifestPath"
    Write-Output "Release:  $zipTarget"
    Write-Output "SHA-256:  $((Get-FileHash -LiteralPath $zipTarget -Algorithm SHA256).Hash.ToLowerInvariant())"
} finally {
    # Remove only this invocation's temporary export.
    $scratch = $temp
    $parent = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
    if ([IO.Directory]::Exists($scratch) -and
        ([IO.Path]::GetFullPath([IO.Path]::GetDirectoryName($scratch))).TrimEnd('\','/') -eq $parent.TrimEnd('\','/') -and
        (Split-Path $scratch -Leaf) -like 'drewski-release-*') {
        [IO.Directory]::Delete($scratch,$true)
    }
}
