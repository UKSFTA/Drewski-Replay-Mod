[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$ArmaPath,
    [string]$OutputDirectory,
    [string]$Hemtt = 'hemtt',
    [string]$Node = 'node'
)
$ErrorActionPreference = 'Stop'
$repository = (Get-Item -LiteralPath (Join-Path $PSScriptRoot '..')).FullName
. (Join-Path $PSScriptRoot 'Release-Archive.ps1')
if (!$OutputDirectory) { $OutputDirectory = Join-Path $repository 'releases' }
$output = [IO.Path]::GetFullPath($OutputDirectory)
if (!(Test-Path -LiteralPath (Join-Path $ArmaPath 'Heli\Addons\cargoposes_f_heli.pbo') -PathType Leaf) -and
    !(Test-Path -LiteralPath (Join-Path $ArmaPath 'Heli\addons\cargoposes_f_heli.pbo') -PathType Leaf)) {
    throw 'Select the Arma 3 installation that contains Heli/Addons/cargoposes_f_heli.pbo.'
}
# The PBO bytes must not depend on the commit. HEMTT adds a `git` property when
# it finds a repository, so the build runs from an export with no .git.
$temp = Join-Path ([IO.Path]::GetTempPath()) ('drewski-release-'+[guid]::NewGuid().ToString('N'))
$package = Join-Path $temp 'package'
$zip = Join-Path $temp 'source.zip'
$project = Join-Path $repository '.hemtt/project.toml'
$version = Get-PinnedVersion -ProjectFile $project
$prefix = Get-ProjectPrefix -ProjectFile $project
$epoch = $null
if ($env:SOURCE_DATE_EPOCH) { $epoch = [long]$env:SOURCE_DATE_EPOCH }
# One timestamp from the pinned version, or from SOURCE_DATE_EPOCH when the
# caller states one, so two builds of one source state the same time.
$ticks = Get-ReleaseTicks -Version $version -SourceDateEpoch $epoch

# One build from one export, packed by this script: HEMTT writes meta.cpp with
# the build time and archives with the build time on every entry, so the ZIP is
# packed here with a fixed time instead.
function Invoke-ReleaseBuild([string]$Source, [string]$NodePath, [string]$HemttPath) {
    Push-Location $Source
    try {
        & $NodePath viewer/generate-hemtt.cjs $ArmaPath
        if ($LASTEXITCODE -ne 0) { throw 'The viewer generator failed.' }
        & $HemttPath check -p -e
        if ($LASTEXITCODE -ne 0) { throw 'hemtt check failed.' }
        & $HemttPath release --no-sign --no-bin
        if ($LASTEXITCODE -ne 0) { throw 'hemtt release failed.' }
    } finally {
        Pop-Location
    }
    $mod = Join-Path $Source '.hemttout/release'
    if (!(Test-Path -LiteralPath (Join-Path $mod 'meta.cpp') -PathType Leaf)) {
        throw 'hemtt release produced no meta.cpp.'
    }
    Set-ReleaseMeta -Path (Join-Path $mod 'meta.cpp') -Ticks $ticks
    $manifest = @()
    foreach ($pbo in (Get-ChildItem -LiteralPath (Join-Path $mod 'addons') -File -Filter '*.pbo' | Sort-Object Name)) {
        $manifest += [pscustomobject]@{
            path = 'addons/'+$pbo.Name
            sha256 = (Get-FileHash -LiteralPath $pbo.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
        }
    }
    if ($manifest.Count -ne 3) { throw "Expected three addon PBOs, found $($manifest.Count)." }
    $manifest += [pscustomobject]@{
        path = 'mod.cpp'
        sha256 = (Get-FileHash -LiteralPath (Join-Path $mod 'mod.cpp') -Algorithm SHA256).Hash.ToLowerInvariant()
    }
    $archive = Join-Path $Source ('releases/'+$prefix+'-'+$version+'.zip')
    New-ReleaseArchive -ReleaseDirectory $mod -ZipPath $archive -EntryRoot ('@'+$prefix)
    return [pscustomobject]@{
        manifest = $manifest
        zip = $archive
        zipHash = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant()
    }
}

try {
    [void][IO.Directory]::CreateDirectory($temp)
    & git -C $repository archive --format=zip -o $zip HEAD
    if ($LASTEXITCODE -ne 0) { throw 'git archive failed.' }
    [void][IO.Directory]::CreateDirectory($package)
    Expand-Archive -LiteralPath $zip -DestinationPath (Join-Path $package 'first') -Force
    Expand-Archive -LiteralPath $zip -DestinationPath (Join-Path $package 'second') -Force
    foreach ($export in @('first','second')) {
        if (Test-Path -LiteralPath (Join-Path $package "$export/.git")) { throw 'The export must not contain .git.' }
    }
    # The gate builds the same source twice: a differing PBO or ZIP hash fails
    # the release here instead of being noticed after publication.
    $first = Invoke-ReleaseBuild -Source (Join-Path $package 'first') -NodePath $Node -HemttPath $Hemtt
    $second = Invoke-ReleaseBuild -Source (Join-Path $package 'second') -NodePath $Node -HemttPath $Hemtt
    $firstPbo = ($first.manifest | ForEach-Object { "$($_.sha256)  $($_.path)" }) -join "`n"
    $secondPbo = ($second.manifest | ForEach-Object { "$($_.sha256)  $($_.path)" }) -join "`n"
    if ($firstPbo -ne $secondPbo) {
        throw "The two builds produced different PBOs.`n$firstPbo`n$secondPbo"
    }
    if ($first.zipHash -ne $second.zipHash) {
        throw "The two builds produced different ZIPs: $($first.zipHash) and $($second.zipHash)."
    }
    $manifestPath = Join-Path $repository 'scripts/viewer-hashes.json'
    $json = ($first.manifest | ConvertTo-Json -Depth 3)+[Environment]::NewLine
    [IO.File]::WriteAllText($manifestPath,$json)
    [void][IO.Directory]::CreateDirectory($output)
    $zipTarget = Join-Path $output (Split-Path $first.zip -Leaf)
    [IO.File]::Copy($first.zip,$zipTarget,$true)
    [IO.File]::Copy($manifestPath,(Join-Path $output 'viewer-hashes.json'),$true)
    foreach ($row in $first.manifest) { Write-Output "$($row.sha256)  $($row.path)" }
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
