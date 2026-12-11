// Sling loads: the recorder sends the helicopter, the cargo and the rope length, and
// the replay rebuilds the rope. No rope samples are stored.
BRP_slingRopes=[];
BRP_slingLimit=8;
BRP_fnc_clearSling={
    {if (!isNull (_x select 2)) then {ropeDestroy (_x select 2);};} forEach BRP_slingRopes;
    BRP_slingRopes=[];
};
BRP_fnc_sling={
    params ["_r"];
    if (count _r<5) exitWith {};
    private _heliId=_r select 2;
    private _cargoId=_r select 3;
    private _length=_r select 4;
    if (!(_heliId isEqualType 0) || {!(_cargoId isEqualType 0)}) exitWith {};
    if (!(_length isEqualType 0)) exitWith {};
    // One rope per pair. A detach, a repeat attach or a respawn replaces the old one.
    private _keep=[];
    {
        if ((_x select 0)==_heliId && {(_x select 1)==_cargoId}) then {
            if (!isNull (_x select 2)) then {ropeDestroy (_x select 2);};
        } else {_keep pushBack _x;};
    } forEach BRP_slingRopes;
    BRP_slingRopes=_keep;
    if (_length<0 || {count BRP_slingRopes>=BRP_slingLimit}) exitWith {};
    private _heli=BRP_actors getOrDefault [_heliId,objNull];
    private _cargo=BRP_actors getOrDefault [_cargoId,objNull];
    if (isNull _heli || {isNull _cargo} || {!alive _heli} || {!alive _cargo}) exitWith {};
    _heli enableRopeAttach true; _cargo enableRopeAttach true;
    private _rope=ropeCreate [_heli,[0,0,-1],_cargo,[0,0,0],_length];
    if (!isNull _rope) then {BRP_slingRopes pushBack [_heliId,_cargoId,_rope];};
};
