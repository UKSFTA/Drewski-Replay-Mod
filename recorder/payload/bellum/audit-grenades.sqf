// Optional read-only audit: [] execVM "bellum\audit-grenades.sqf";
// Results use a separate RPT prefix and are not replay packets.
if (!isServer) exitWith {};
if (isNil "BAR_fnc_grenadeClass") then {
    call compile preprocessFileLineNumbers "bellum\grenades.sqf";
};
private _throw = configFile >> "CfgWeapons" >> "Throw";
private _magazines = [];
{
    {_magazines pushBackUnique _x;} forEach getArray (_throw >> _x >> "magazines");
} forEach getArray (_throw >> "muzzles");
private _legacy = 0; private _generated = 0; private _unknown = 0;
{
    private _ammo = getText (configFile >> "CfgMagazines" >> _x >> "ammo");
    private _key = [_ammo,_x] call BAR_fnc_grenadeClass;
    private _source = [_ammo,_x] call BAR_fnc_grenadeSource;
    switch (_source) do {
        case "legacy": {_legacy = _legacy + 1;};
        case "generated": {_generated = _generated + 1;};
        default {_unknown = _unknown + 1;};
    };
    diag_log ("BAR_GRENADE_AUDIT|" + str [_x,_ammo,_key,_source]);
} forEach _magazines;
diag_log format ["BAR_GRENADE_AUDIT_END|%1 Throw magazines, %2 legacy, %3 generated, %4 unknown",count _magazines,_legacy,_generated,_unknown];
