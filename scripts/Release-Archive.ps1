# Deterministic release pieces. Dot-source this file, then use:
#   Get-ReleaseTicks   - the meta.cpp timestamp, from the pinned version or SOURCE_DATE_EPOCH
#   Set-ReleaseMeta    - write that timestamp into meta.cpp with fixed line endings
#   New-ReleaseArchive - pack the release folder with a fixed entry order and time
# HEMTT stamps meta.cpp with the build time and its archive keeps the build time
# on every entry, so two builds of one source produced two ZIP hashes. The PBOs
# and mod.cpp were already byte-identical.

function Get-ReleaseTicks {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][string]$Version,
        [Nullable[long]]$SourceDateEpoch
    )
    # .NET ticks count 100 ns units from 0001-01-01, which is the form Arma reads.
    $epoch=[datetime]'0001-01-01'
    if ($null -ne $SourceDateEpoch) {
        return ([DateTimeOffset]::FromUnixTimeSeconds($SourceDateEpoch).UtcDateTime-$epoch).Ticks
    }
    $parts=$Version.Split('.')
    if ($parts.Count -ne 3) { throw "The pinned version is not MAJOR.MINOR.PATCH: $Version" }
    $numbers=@()
    foreach ($part in $parts) {
        $number=0
        if (![int]::TryParse($part,[ref]$number) -or $number -lt 0) { throw "The pinned version is not MAJOR.MINOR.PATCH: $Version" }
        $numbers+=$number
    }
    # One step per release, counted from the Arma 3 release date, so the value
    # changes with the version and never with the clock or the commit.
    $steps=($numbers[0]*365)+($numbers[1]*31)+$numbers[2]
    return ([datetime]::SpecifyKind([datetime]'2013-03-05',[DateTimeKind]::Utc).AddDays($steps)-$epoch).Ticks
}

function Get-PinnedVersion {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][string]$ProjectFile)
    $text=[IO.File]::ReadAllText($ProjectFile)
    $read={
        param($name)
        $match=[regex]::Match($text,'(?m)^'+$name+'\s*=\s*(\d+)\s*$')
        if (!$match.Success) { throw "The project file states no $name." }
        return $match.Groups[1].Value
    }
    return (& $read 'major')+'.'+(& $read 'minor')+'.'+(& $read 'patch')
}

function Get-ProjectPrefix {
    [CmdletBinding()]
    param([Parameter(Mandatory=$true)][string]$ProjectFile)
    $match=[regex]::Match([IO.File]::ReadAllText($ProjectFile),'(?m)^prefix\s*=\s*"([^"]+)"\s*$')
    if (!$match.Success) { throw 'The project file states no prefix.' }
    return $match.Groups[1].Value
}

function Set-ReleaseMeta {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][string]$Path,
        [Parameter(Mandatory=$true)][long]$Ticks
    )
    if (![IO.File]::Exists($Path)) { throw "The release holds no meta.cpp: $Path" }
    # One line ending and one timestamp, whatever the host and the build time.
    $text=[IO.File]::ReadAllText($Path).Replace("`r`n","`n")
    $line='timestamp = '+$Ticks+';'
    if ([regex]::IsMatch($text,'(?m)^timestamp\s*=\s*\d+;')) {
        $text=[regex]::Replace($text,'(?m)^timestamp\s*=\s*\d+;',$line)
    } else {
        $text=$text.TrimEnd()+"`n"+$line+"`n"
    }
    [IO.File]::WriteAllText($Path,$text,[Text.UTF8Encoding]::new($false))
}

function New-ReleaseArchive {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][string]$ReleaseDirectory,
        [Parameter(Mandatory=$true)][string]$ZipPath,
        [string]$EntryRoot = ''
    )
    if (![IO.Directory]::Exists($ReleaseDirectory)) { throw "No release folder to pack: $ReleaseDirectory" }
    Add-Type -AssemblyName System.IO.Compression,System.IO.Compression.FileSystem
    # 1980-01-01 is the first time a ZIP entry can state, and it does not move.
    $stamp=[DateTimeOffset]::new(1980,1,1,0,0,0,[TimeSpan]::Zero)
    $root=[IO.Path]::GetFullPath($ReleaseDirectory).TrimEnd([IO.Path]::DirectorySeparatorChar)
    $names=[Collections.Generic.List[string]]::new()
    foreach ($file in (Get-ChildItem -LiteralPath $root -Recurse -File)) {
        $names.Add($file.FullName.Substring($root.Length+1).Replace('\','/'))
    }
    $ordered=$names.ToArray()
    [Array]::Sort($ordered,[StringComparer]::Ordinal)
    $full=[IO.Path]::GetFullPath($ZipPath)
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($full))
    if ([IO.File]::Exists($full)) { [IO.File]::Delete($full) }
    $archive=[IO.Compression.ZipFile]::Open($full,[IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($name in $ordered) {
            $file=Join-Path $root $name.Replace('/','\')
            $entryName=$name
            if ($EntryRoot) { $entryName=$EntryRoot.TrimEnd('/')+'/'+$name }
            # The time is set before the entry opens, which is the last moment
            # the archive allows it.
            $entry=$archive.CreateEntry($entryName,[IO.Compression.CompressionLevel]::Optimal)
            $entry.LastWriteTime=$stamp
            $reader=[IO.File]::OpenRead($file)
            try {
                $stream=$entry.Open()
                try { $reader.CopyTo($stream) } finally { $stream.Dispose() }
            } finally {
                $reader.Dispose()
            }
        }
    } finally {
        $archive.Dispose()
    }
}
