#requires -Version 5.1
$ErrorActionPreference = 'Stop'
$install = Join-Path (Split-Path $PSScriptRoot) 'Install-Recorder.ps1'
$parent = [IO.Path]::GetTempPath()
$area = [IO.Path]::Combine($parent,'Drewski-recorder-test-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($area)
function Write-Source([string]$File,[string]$Text) { [IO.File]::WriteAllText($File,$Text,[Text.UTF8Encoding]::new($false)) }
function New-TestMission([string]$Name) {
    $dir = [IO.Directory]::CreateDirectory([IO.Path]::Combine($area,$Name+'.VR')).FullName
    Write-Source (Join-Path $dir 'mission.sqm') 'version=12;'
    return $dir
}
function Expect([bool]$Pass,[string]$Description) {
    if (!$Pass) { throw $Description }
}
function Expect-Rejection([string]$Dir,[string]$Message) {
    try { $null = & $install -MissionPath $Dir } catch {
        if ($_.Exception.Message -notlike "*$Message*") { throw }
        return
    }
    throw "Expected installer to reject: $Message"
}
try {
    $vanilla = New-TestMission 'Blank [] & space'
    $empty = [IO.Path]::Combine($vanilla,'empty.hpp')
    Write-Source $empty ''
    $null = & $install -MissionPath $vanilla -CheckOnly
    Expect (!(Test-Path -LiteralPath (Join-Path $vanilla 'bellum'))) 'CheckOnly wrote the recorder'
    $refused = $false
    try { $null = & $install -MissionPath $vanilla -RequireInstalled } catch { $refused=$_.Exception.Message -like '*needs installation*' }
    Expect $refused 'Export preflight failed to reject an uninstalled mission'
    Expect (!(Test-Path -LiteralPath (Join-Path $vanilla 'bellum'))) 'RequireInstalled mutated a fresh mission'
    $null = & $install -MissionPath (Join-Path $vanilla 'mission.sqm')
    $null = & $install -MissionPath $vanilla -RequireInstalled
    $payloadDir = Join-Path (Join-Path (Split-Path $PSScriptRoot) 'payload') 'bellum'
    $expected = (Get-ChildItem -LiteralPath $payloadDir -File).Count
    Expect ((Get-ChildItem -LiteralPath (Join-Path $vanilla 'bellum') -File).Count -eq $expected) 'Payload incomplete'
    Expect (!(Test-Path -LiteralPath (Join-Path $vanilla 'description.ext'))) 'Invented a mission-wide policy'
    Expect ((& $install -MissionPath $vanilla | Out-String) -match 'already installed') 'Repeated install was not idempotent'
    $custom = Join-Path $vanilla 'bellum\config.sqf'
    Write-Source $custom 'customized recorder config'
    Expect-Rejection $vanilla 'customized'
    Expect ([IO.File]::ReadAllText($custom) -eq 'customized recorder config') 'Overwrote custom code'

    $mod = New-TestMission 'Included policy'
    Write-Source (Join-Path $mod 'description.ext') '#include "policy.hpp"'
    Write-Source (Join-Path $mod 'commands.hpp') 'class TAG_fnc_ping { allowedTargets=2; };'
    $policy = Join-Path $mod 'policy.hpp'
    $policyText = 'class CfgRemoteExec { class Functions { mode=1; jip=1;' + [Environment]::NewLine + '#include "commands.hpp"' + [Environment]::NewLine + '}; class Commands { mode=0; }; };'
    Write-Source $policy $policyText
    $init = Join-Path $mod 'init.sqf'
    $initText = ('// [] execVM "bellum\init.sqf";' + [char]10 + 'if (!isServer) exitWith {};')
    [IO.File]::WriteAllText($init,$initText,[Text.UTF8Encoding]::new($true))
    $null = & $install -MissionPath $mod
    Expect ([BitConverter]::ToString([IO.File]::ReadAllBytes($init),0,3) -eq 'EF-BB-BF') 'UTF8 BOM lost'
    Expect ([IO.File]::ReadAllText($init).EndsWith($initText)) 'Altered mission startup code'
    Expect ([IO.File]::ReadAllText($policy).Contains('class BAR_fnc_receive { allowedTargets = 2')) 'Server rule missing'
    Expect ([IO.File]::ReadAllText($policy).Contains('class BAR_fnc_deliveryAck { allowedTargets = 1')) 'Ack rule missing'
    Expect ([IO.File]::ReadAllText($policy).Contains('class Commands { mode=0; }')) 'Changed Commands policy'
    $backups = Get-ChildItem -LiteralPath (Join-Path $area '.drewski-replay-backups\Included policy.VR') -Directory
    Expect ([IO.File]::ReadAllText((Join-Path $backups[0].FullName 'policy.hpp')) -ceq $policyText) 'Missing exact policy backup'
    Expect ((& $install -MissionPath $mod | Out-String) -match 'already installed') 'Whitelist duplicated on reinstall'

    $included = New-TestMission 'Rules provided by payload'
    Write-Source (Join-Path $included 'description.ext') ('class CfgRemoteExec { class Functions { mode=1;' + [char]10 + '#include "bellum/remoteExec.hpp"' + [char]10 + '};};')
    $null = & $install -MissionPath $included
    Expect (![IO.File]::ReadAllText((Join-Path $included 'description.ext')).Contains('class BAR_fnc_')) 'Duplicated recorder include'

    $blocked = New-TestMission 'Blocked'
    Write-Source (Join-Path $blocked 'description.ext') 'class CfgRemoteExec { class Functions { mode=0; }; };'
    Expect-Rejection $blocked 'blocks remote functions'
    Expect (!(Test-Path -LiteralPath (Join-Path $blocked 'bellum'))) 'Partial install on rejected mission policy'
    Write-Source (Join-Path $blocked 'description.ext') 'class CfgRemoteExec { class Functions {mode=1; class BAR_fnc_receive {allowedTargets=1;};};};'
    Expect-Rejection $blocked 'needs allowedTargets'
    Write-Source (Join-Path $blocked 'description.ext') '#include "..\external.hpp"'
    Expect-Rejection $blocked 'leaves the selected directory'
    Write-Output 'PASS: preview, vanilla, reinstall, custom file protection, encoding, backup, local includes, both routes, disabled and conflicting policies, boundary checks.'
} finally {
    $full = [IO.Path]::GetFullPath($area)
    if ([IO.Path]::GetDirectoryName($full).TrimEnd('\') -ieq $parent.TrimEnd('\') -and [IO.Path]::GetFileName($full) -match '^Drewski-recorder-test-[0-9a-f]{32}$') {
        Remove-Item -LiteralPath $full -Recurse -Force
    }
}
