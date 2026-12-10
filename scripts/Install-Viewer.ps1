[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$ServerDirectory,
    [string]$SourceDirectory
)
$ErrorActionPreference = 'Stop'
$server = (Get-Item -LiteralPath $ServerDirectory).FullName
if (!(Test-Path -LiteralPath (Join-Path $server 'arma3server_x64.exe') -PathType Leaf) -and
    !(Test-Path -LiteralPath (Join-Path $server 'arma3server.exe') -PathType Leaf)) {
    throw 'Select the folder containing the dedicated server executable arma3server_x64.exe.'
}
$root = (Get-Item -LiteralPath (Join-Path $PSScriptRoot '..')).FullName
if ((Split-Path $root -Leaf) -eq 'Support') { $root = Split-Path $root -Parent }
$manifest = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'viewer-hashes.json') -Raw | ConvertFrom-Json
$candidates = if ($SourceDirectory) { @($SourceDirectory) } else {
    @((Join-Path $root 'viewer\@DrewskiReplayMod'), (Join-Path $root 'viewer'), $root)
}
$source = $null
foreach ($candidate in $candidates) {
    if (!(Test-Path -LiteralPath $candidate -PathType Container)) { continue }
    $folder = (Resolve-Path -LiteralPath $candidate).Path
    $complete = $true
    foreach ($row in $manifest) {
        if (!(Test-Path -LiteralPath (Join-Path $folder $row.path) -PathType Leaf)) { $complete = $false; break }
    }
    if ($complete) { $source = $folder; break }
}
if (!$source) {
    throw 'Choose the folder that holds the viewer release, with mod.cpp and the addons folder. Pass it as -SourceDirectory.'
}
$mod = Join-Path $server '@DrewskiReplayMod'
$keyDir = Join-Path $server 'keys'
# The public key is optional while the release is unsigned.
$keyRow = @($manifest | Where-Object { $_.path -match '^keys/[^/]+\.bikey$' })
if ($keyRow.Count -gt 1) { throw 'The integrity manifest names more than one server key.' }
$keyName = if ($keyRow.Count -eq 1) { Split-Path -Leaf $keyRow[0].path } else { $null }
$key = if ($keyName) { Join-Path $keyDir $keyName } else { $null }
function Require-Hash($file,$hash) {
    if (!(Test-Path -LiteralPath $file -PathType Leaf) -or (Get-FileHash -LiteralPath $file).Hash -ne $hash) {
        throw "Different or missing file: $file. Preserve the old copy and retry with the complete matching viewer."
    }
}
function Reject-Link($path) {
    if ((Test-Path -LiteralPath $path) -and ((Get-Item -Force -LiteralPath $path).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "Choose an installation with ordinary files and folders. Found a link at $path"
    }
}
foreach ($row in $manifest) { Require-Hash (Join-Path $source $row.path) $row.sha256 }
Reject-Link $mod
Reject-Link $keyDir
if ($key) { Reject-Link $key }
if ($key -and [IO.File]::Exists($key)) { Require-Hash $key $keyRow[0].sha256 }
$description=Join-Path $mod 'mod.cpp'
$replaceDescription=$false
# PBO names from the previous compressed build. They collide with the dr_*.pbo
# names, so an upgrade moves them into a backup folder instead of refusing.
$legacyNames=@('br103_goggles.pbo','dr364seats.pbo','dr_portable.pbo')
$legacyKey=Join-Path $keyDir 'DrewskiReplayMod2026.bikey'
$missing=@()
if ([IO.Directory]::Exists($mod)) {
    Reject-Link $description
    $addonDir=Join-Path $mod 'addons'
    $legacy=@()
    if ([IO.Directory]::Exists($addonDir)) {
        foreach ($name in $legacyNames) {
            $pattern=[regex]::Escape($name)
            $legacy+=@(Get-ChildItem -LiteralPath $addonDir -File -Filter "$name*" |
                Where-Object { $_.Name -eq $name -or $_.Name -match "^$pattern\..*\.bisign$" })
        }
    }
    if ($legacy.Count -gt 0 -or [IO.File]::Exists($legacyKey)) {
        $stamp=Get-Date -Format 'yyyyMMdd-HHmmss'
        $backup=Join-Path $mod ".drewski-replay-backup-$stamp"
        $suffix=2
        while ([IO.Directory]::Exists($backup)) { $backup=Join-Path $mod ".drewski-replay-backup-$stamp-$suffix"; $suffix++ }
        if ($legacy.Count -gt 0) {
            $backupAddons=Join-Path $backup 'addons'
            [void][IO.Directory]::CreateDirectory($backupAddons)
            foreach ($file in $legacy) { [IO.File]::Move($file.FullName,(Join-Path $backupAddons $file.Name)) }
        }
        if ([IO.File]::Exists($legacyKey)) {
            $backupKeys=Join-Path $backup 'keys'
            [void][IO.Directory]::CreateDirectory($backupKeys)
            [IO.File]::Move($legacyKey,(Join-Path $backupKeys (Split-Path -Leaf $legacyKey)))
        }
        Write-Output "Moved the previous viewer files to $backup"
    }
    $previousDescription='e07fd26dad2e31a1d115d27f97fd15b0b40d00be5301d59bfc5ab34e01c694c2'
    $replaceDescription=([IO.File]::Exists($description) -and (Get-FileHash -LiteralPath $description).Hash -eq $previousDescription)
    foreach ($row in $manifest) {
        if ($row.path -eq 'mod.cpp' -and $replaceDescription) {continue}
        $target=Join-Path $mod $row.path
        if ([IO.File]::Exists($target)) { Require-Hash $target $row.sha256 } else { $missing+=$row.path }
    }
    $known = @($manifest | ForEach-Object { ($_.path -replace '\\','/') })
    if ([IO.Directory]::Exists($addonDir)) {
        foreach ($addon in (Get-ChildItem -LiteralPath $addonDir -File -Filter '*.pbo')) {
            if ("addons/$($addon.Name)" -notin $known) { throw "Existing viewer also loads $($addon.Name). Move the old mod folder before installing this one." }
        }
    }
}
$stage = Join-Path $server ('.drewski-viewer-'+[guid]::NewGuid().ToString('N'))
$keyTmp = Join-Path $keyDir ('.drewski-key-'+[guid]::NewGuid().ToString('N'))
try {
    if ($replaceDescription) {
        $updated="$stage.cpp"
        $previous="$stage.previous"
        try {
            [IO.File]::Copy((Join-Path $source 'mod.cpp'),$updated,$false)
            Require-Hash $description $previousDescription
            [IO.File]::Replace($updated,$description,$previous)
        } finally { foreach ($temp in @($updated,$previous)) {if ([IO.File]::Exists($temp)){[IO.File]::Delete($temp)}} }
    }
    if (![IO.Directory]::Exists($mod)) {
        [void][IO.Directory]::CreateDirectory($stage)
        foreach ($row in $manifest) {
            $dest = Join-Path $stage $row.path
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dest))
            [IO.File]::Copy((Join-Path $source $row.path),$dest,$false)
            Require-Hash $dest $row.sha256
        }
        [IO.Directory]::Move($stage,$mod)
        Write-Output "Installed viewer mod in $mod"
    } elseif ($missing.Count -gt 0) {
        [void][IO.Directory]::CreateDirectory($stage)
        foreach ($row in $manifest) {
            if ($row.path -notin $missing) { continue }
            $dest = Join-Path $stage $row.path
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dest))
            [IO.File]::Copy((Join-Path $source $row.path),$dest,$false)
            Require-Hash $dest $row.sha256
        }
        foreach ($row in $manifest) {
            if ($row.path -notin $missing) { continue }
            $dest = Join-Path $mod $row.path
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dest))
            [IO.File]::Move((Join-Path $stage $row.path),$dest)
        }
        Write-Output "Updated viewer mod in $mod"
    }
    if ($key -and ![IO.File]::Exists($key)) {
        [void][IO.Directory]::CreateDirectory($keyDir)
        [IO.File]::Copy((Join-Path $source "keys/$keyName"),$keyTmp,$false)
        Require-Hash $keyTmp $keyRow[0].sha256
        [IO.File]::Move($keyTmp,$key)
    }
    if ($key) {
        Write-Output "Verified viewer files and public key. Add @DrewskiReplayMod to the server's regular mod preset."
    } else {
        Write-Output "Verified viewer files. This release is unsigned, so no server key was installed. Add @DrewskiReplayMod to the server's regular mod preset."
    }
} finally {
    if ([IO.File]::Exists($keyTmp)) { [IO.File]::Delete($keyTmp) }
    # Remove only files from this invocation's unique staging directory.
    if ([IO.Directory]::Exists($stage)) {
        foreach ($row in $manifest) {
            $file = Join-Path $stage $row.path
            if ([IO.File]::Exists($file)) { [IO.File]::Delete($file) }
        }
        foreach ($sub in 'addons','keys') {
            $dir = Join-Path $stage $sub
            if ([IO.Directory]::Exists($dir)) { [IO.Directory]::Delete($dir,$false) }
        }
        [IO.Directory]::Delete($stage,$false)
    }
}
