// Generated layer for throwable classes the recorded table does not name.
// Recorded effect ids never change: the static table is consulted first, and
// this layer answers only for a class it leaves empty. Ids derive from the
// class name, so the same class always yields the same id on every machine.
BAR_grenadeGeneratedLimit = 512;
BAR_grenadeGeneratedUnknown = 0;
BAR_fnc_grenadeId = {
    // Eight base-36 characters of a DJB2 hash. Digits are extracted as
    // integers, so no float formatting can round or shorten the id, and the
    // arithmetic stays below 2^53 on every client.
    params ["_class"];
    private _hash = 5381;
    { _hash = (_hash * 33 + _x) mod 2147483647; } forEach (toArray (toLower _class));
    private _text = "";
    for "_i" from 1 to 8 do {
        _text = ("0123456789abcdefghijklmnopqrstuvwxyz" select [(_hash mod 36),1]) + _text;
        _hash = floor (_hash / 36);
    };
    _text
};
BAR_fnc_grenadeClassified = {
    // A thrown round carries a hand-thrown simulation and a visible result:
    // an explosion, a surface hit, a smoke effect or a smoke colour. Anything
    // else is left unknown rather than guessed.
    params ["_ammo"];
    private _cfg = configFile >> "CfgAmmo" >> _ammo;
    if (!isClass _cfg) exitWith {false};
    private _sim = toLower getText (_cfg >> "simulation");
    if (!(_sim in ["shotgrenade","shotsmoke","shotsmokex","shotilluminating","shottimebomb","shotmine"])) exitWith {false};
    (getText (_cfg >> "explosionEffects") != "" || {getNumber (_cfg >> "hit") > 0} || {getText (_cfg >> "effectsSmoke") != ""} || {count getArray (_cfg >> "smokeColor") > 0})
};
BAR_fnc_grenadeBuild = {
    BAR_grenadeGenerated = createHashMap;
    private _claimed = createHashMap;
    private _magazines = [];
    private _throw = configFile >> "CfgWeapons" >> "Throw";
    {
        { _magazines pushBackUnique _x; } forEach getArray (_throw >> _x >> "magazines");
    } forEach getArray (_throw >> "muzzles");
    {
        if (count BAR_grenadeGenerated < BAR_grenadeGeneratedLimit) then {
            private _lowerMag = toLower _x;
            // A static entry keeps its recorded id; this layer never overwrites one.
            if ((BAR_grenadeMagazines getOrDefault [_lowerMag,""]) == "") then {
                private _ammo = getText (configFile >> "CfgMagazines" >> _x >> "ammo");
                private _lowerAmmo = toLower _ammo;
                if ((BAR_grenadeAmmo getOrDefault [_lowerAmmo,""]) == "") then {
                    if ([_ammo] call BAR_fnc_grenadeClassified) then {
                        private _id = "gen." + ([_lowerAmmo] call BAR_fnc_grenadeId);
                        private _owner = _claimed getOrDefault [_id,""];
                        if (_owner != "" && {_owner != _lowerMag}) then {
                            // A hash collision stays unknown; two classes never share an id.
                            BAR_grenadeGeneratedUnknown = BAR_grenadeGeneratedUnknown + 1;
                        } else {
                            _claimed set [_id,_lowerMag];
                            BAR_grenadeGenerated set [_lowerMag,_id];
                            BAR_grenadeGenerated set [_lowerAmmo,_id];
                        };
                    } else {
                        BAR_grenadeGeneratedUnknown = BAR_grenadeGeneratedUnknown + 1;
                    };
                };
            };
        } else {
            BAR_grenadeGeneratedUnknown = BAR_grenadeGeneratedUnknown + 1;
        };
    } forEach _magazines;
    diag_log format ["BAR_GRENADE_CATALOG|generated=%1|unknown=%2",count BAR_grenadeGenerated,BAR_grenadeGeneratedUnknown];
};
