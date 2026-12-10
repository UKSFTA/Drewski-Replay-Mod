[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$DestinationZip,
    [Parameter(Mandatory=$true)][string]$ViewerRelease
)
$ErrorActionPreference='Stop'
$root=(Get-Item -LiteralPath (Join-Path $PSScriptRoot '..')).FullName
$zipPath=[IO.Path]::GetFullPath($DestinationZip)
if ([IO.File]::Exists($zipPath)) { throw 'Choose a new filename for the package.' }
if ($zipPath.StartsWith($root+[IO.Path]::DirectorySeparatorChar,[StringComparison]::OrdinalIgnoreCase)) { throw 'Put the ZIP outside the source checkout.' }
Add-Type -AssemblyName System.IO.Compression,System.IO.Compression.FileSystem
# The toolkit ships the launcher mod at viewer/@DrewskiReplayMod. The HEMTT
# release names its mod folder @dr, and the PBO class names do not depend on the
# folder name, so stage the release under the packaged path.
$temp=Join-Path ([IO.Path]::GetTempPath()) ('drewski-package-'+[guid]::NewGuid().ToString('N'))
$stage=Join-Path $temp 'stage'
$release=Join-Path $temp 'release'
$modStage=Join-Path (Join-Path $stage 'viewer') '@DrewskiReplayMod'
function Resolve-ReleaseRoot($path) {
    if ([IO.Directory]::Exists($path)) {
        $nested=Join-Path $path '@dr'
        if ([IO.Directory]::Exists($nested)) { return $nested }
        return $path
    }
    if ([IO.File]::Exists($path) -and [IO.Path]::GetExtension($path) -eq '.zip') {
        [void][IO.Directory]::CreateDirectory($release)
        Expand-Archive -LiteralPath $path -DestinationPath $release -Force
        $nested=Join-Path $release '@dr'
        if (![IO.Directory]::Exists($nested)) { throw "The viewer release ZIP has no @dr folder: $path" }
        return $nested
    }
    throw "Viewer release not found: $path. Pass the ZIP from scripts/Release-Viewer.ps1 or an extracted @dr folder."
}
function Require-Hash($file,$hash,$label) {
    if (!$label) { $label=$file }
    if (!(Test-Path -LiteralPath $file -PathType Leaf) -or (Get-FileHash -LiteralPath $file).Hash -ne $hash) {
        throw "Different or missing file: $label. Preserve the old copy and retry with the complete matching viewer."
    }
}
$partial=$zipPath+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
$files=[Collections.Generic.List[string]]::new()
$archiveNames=@{}
$members=@{}
try {
    $releaseRoot=Resolve-ReleaseRoot ([IO.Path]::GetFullPath($ViewerRelease))
    if (![IO.File]::Exists((Join-Path $releaseRoot 'mod.cpp')) -or
        !(Test-Path -LiteralPath (Join-Path $releaseRoot 'addons') -PathType Container)) {
        throw "The viewer release has no mod.cpp or addons folder: $releaseRoot"
    }
    [void][IO.Directory]::CreateDirectory((Join-Path $modStage 'addons'))
    foreach($pbo in (Get-ChildItem -LiteralPath (Join-Path $releaseRoot 'addons') -File -Filter '*.pbo')){
        [IO.File]::Copy($pbo.FullName,(Join-Path (Join-Path $modStage 'addons') $pbo.Name),$false)
    }
    [IO.File]::Copy((Join-Path $releaseRoot 'mod.cpp'),(Join-Path $modStage 'mod.cpp'),$false)
    $releaseKeys=Join-Path $releaseRoot 'keys'
    if ([IO.Directory]::Exists($releaseKeys)) {
        [void][IO.Directory]::CreateDirectory((Join-Path $modStage 'keys'))
        foreach($key in (Get-ChildItem -LiteralPath $releaseKeys -File -Filter '*.bikey')){
            [IO.File]::Copy($key.FullName,(Join-Path (Join-Path $modStage 'keys') $key.Name),$false)
        }
    }
    $manifest=Get-Content -LiteralPath (Join-Path $root 'scripts/viewer-hashes.json') -Raw | ConvertFrom-Json
    foreach($row in $manifest){ Require-Hash (Join-Path $modStage $row.path) $row.sha256 ($row.path+' from '+$releaseRoot) }
    foreach($file in (Get-ChildItem -LiteralPath $modStage -Recurse -File)){
        $rel='viewer/@DrewskiReplayMod/'+$file.FullName.Substring($modStage.Length+1).Replace('\','/')
        if($rel -notmatch '^viewer/@DrewskiReplayMod/(?:addons/[^/]+\.pbo|keys/[^/]+\.bikey|mod\.cpp)$'){throw "Unreviewed package member $rel"}
        $archiveNames[$file.FullName]=$rel
        $files.Add($file.FullName)
    }
    # Only ship the runtime folders, manuals and their explicitly recognized file types.
    # QA runs, local settings and source-control metadata have no place in a release archive.
    foreach ($relative in 'Drewski Replay Tools.exe','Start here.txt','docs/Using the toolkit.md','docs/Server-admin-guide.md','docs/Third-party notices.md','runtime/node.exe','runtime/NODE-LICENSE.txt','scripts/mission-files.cjs','scripts/Install-Viewer.ps1','scripts/viewer-hashes.json','producer/cli/bin/win-x64/drewski-replay.exe') {
        $file=Join-Path $root $relative
        if (!([IO.File]::Exists($file))) {throw "Required distribution file is missing: $relative"}
        $files.Add($file)
    }
    foreach($folder in 'recorder','producer'){
        $base=Join-Path $root $folder
        foreach($file in (Get-ChildItem -LiteralPath $base -Recurse -File)){
            $relative=$file.FullName.Substring($root.Length+1).Replace('\','/')
            if($relative -match '/tests/|/AUDIT\.md$|/.*validation.*\.json$|^producer/cli/|^producer/sidecar/'){continue}
            $allowed=$file.Extension -in '.sqf','.sqm','.hpp','.ext','.cs','.cpp','.ps1','.cjs','.txt','.md','.json'
            $allowed=$allowed -or ($relative -in 'producer/portable/lib/deflate.dll','producer/portable/lib/deflate-helper.exe','producer/rpt/BellumArchive.exe')
            if(!$allowed){throw "Unreviewed package member $relative"}
            $files.Add($file.FullName)
        }
    }
    foreach($needed in 'producer/Convert-Replay.ps1','recorder/Install-Recorder.ps1'){
        if(!(Test-Path -LiteralPath (Join-Path $root $needed) -PathType Leaf)){throw "Missing $needed"}
    }
    if(!(Test-Path -LiteralPath (Join-Path $modStage 'mod.cpp') -PathType Leaf)){throw 'Missing viewer/@DrewskiReplayMod/mod.cpp'}
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($zipPath))
    $archive=[IO.Compression.ZipFile]::Open($partial,[IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach($file in ($files | Sort-Object -Unique)){
            $rel=if($archiveNames.ContainsKey($file)){$archiveNames[$file]}else{$file.Substring($root.Length+1).Replace('\','/')}
            $rel=$rel -replace '^producer/cli/bin/[^/]+/drewski-replay\.exe$','producer/cli/drewski-replay.exe'
            if ($rel -match '^(producer|recorder|runtime|scripts)/') { $rel='Support/'+$rel }
            $name='Drewski Replay Tools/'+$rel
            $members.Add($name,$file)
            [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive,$file,$name,[IO.Compression.CompressionLevel]::Optimal)
        }
    } finally {$archive.Dispose()}
    $verify=[IO.Compression.ZipFile]::OpenRead($partial)
    try {
        $hash=[Security.Cryptography.SHA256]::Create()
        try {
            foreach($entry in $verify.Entries){
                $sourceFile=$members[$entry.FullName]
                $s=$entry.Open()
                try {$actual=[BitConverter]::ToString($hash.ComputeHash($s)).Replace('-','')} finally {$s.Dispose()}
                if ((Get-FileHash -LiteralPath $sourceFile).Hash -ne $actual) { throw "ZIP verification failed for $($entry.FullName)" }
            }
        } finally {$hash.Dispose()}
    } finally {$verify.Dispose()}
    [IO.File]::Move($partial,$zipPath)
} finally {
    if([IO.File]::Exists($partial)){[IO.File]::Delete($partial)}
    # Remove only this invocation's temporary staging directory.
    $scratch=$temp
    $parent=[IO.Path]::GetFullPath([IO.Path]::GetTempPath())
    if([IO.Directory]::Exists($scratch) -and
        ([IO.Path]::GetFullPath([IO.Path]::GetDirectoryName($scratch))).TrimEnd('\','/') -eq $parent.TrimEnd('\','/') -and
        (Split-Path $scratch -Leaf) -like 'drewski-package-*'){
        [IO.Directory]::Delete($scratch,$true)
    }
}
Get-FileHash -LiteralPath $zipPath
