// Identity metadata only. Projectile sampling and effects keep their existing behavior.
call compile preprocessFileLineNumbers "bellum\grenade-catalog.sqf";
call compile preprocessFileLineNumbers "bellum\grenade-generated.sqf";
BAR_fnc_grenadeSource = {
    // "legacy" keeps every recorded id; "generated" names a class from config.
    params ["_ammo", "_mag"];
    if ((BAR_grenadeAmmo getOrDefault [toLower _ammo, ""]) != "" || {(BAR_grenadeMagazines getOrDefault [toLower _mag, ""]) != ""}) exitWith {"legacy"};
    if (isNil "BAR_grenadeGenerated") then {call BAR_fnc_grenadeBuild;};
    if ((BAR_grenadeGenerated getOrDefault [toLower _mag, ""]) != "" || {(BAR_grenadeGenerated getOrDefault [toLower _ammo, ""]) != ""}) exitWith {"generated"};
    "unknown"
};
BAR_fnc_grenadeClass = {
    params ["_ammo", "_mag"];
    private _a = BAR_grenadeAmmo getOrDefault [toLower _ammo, ""];
    private _m = BAR_grenadeMagazines getOrDefault [toLower _mag, ""];
    if (_a != "" && {_m != ""} && {_a != _m}) exitWith {"unknown"};
    if (_a != "") exitWith {_a};
    if (_m != "") exitWith {_m};
    // Outside the recorded table, a config class still gets a stable id.
    if (isNil "BAR_grenadeGenerated") then {call BAR_fnc_grenadeBuild;};
    private _g = BAR_grenadeGenerated getOrDefault [toLower _mag, ""];
    if (_g == "") then {_g = BAR_grenadeGenerated getOrDefault [toLower _ammo, ""];};
    if (_g != "") exitWith {_g};
    "unknown"
};
BAR_fnc_grenadeType = {
    params ["_unit", "_entity", "_shot", "_time", "_ammo", "_mag"];
    // Definitions are scoped by shooter + first-shot id + start time, so locality
    // transfers cannot alias a new owner's type numbers to a previous owner's.
    if (count _ammo > 128 || {count _mag > 128}) exitWith {
        BAR_localDropped = BAR_localDropped + 1;
        []
    };
    private _cache = _unit getVariable ["BAR_grenadeTypes", createHashMap];
    private _key = str [_entity,_ammo,_mag];
    private _type = _cache getOrDefault [_key, []];
    if (_type isEqualTo []) then {
        _type = [_shot,_time,-100];
        _cache set [_key,_type];
        _unit setVariable ["BAR_grenadeTypes",_cache];
    };
    // Refresh on a later throw after ten seconds, helping recover a lost definition.
    if (diag_tickTime - (_type select 2) >= 10) then {
        private _values = [_ammo,_mag,[_ammo,_mag] call BAR_fnc_grenadeClass];
        {
            [_unit,["gt",_time,_entity,_type select 0,_type select 1,_forEachIndex,toArray _x]] call BAR_fnc_localPush;
        } forEach _values;
        _type set [2,diag_tickTime];
    };
    _type select [0,2]
};
