// Read-only owner-local observers. Never HandleDamage/return a replacement damage.
BAR_fnc_observeVehicleDamage = {
    params ["_o"];
    if (_o isKindOf "CAManBase" || {_o getVariable ["BAR_vehicleDamageObserver",false]}) exitWith {};
    _o setVariable ["BAR_vehicleDamageObserver",true];
    _o addEventHandler ["Dammaged",{
        params ["_vehicle"];
        if (local _vehicle) then {_vehicle setVariable ["BAR_damageDirty",true];};
    }];
    _o addEventHandler ["Killed",{
        params ["_vehicle"];
        if (!local _vehicle || {isNil "BAR_startTime"}) exitWith {};
        private _id=_vehicle getVariable ["BAR_id",-1]; if (_id<0) exitWith {};
        private _t=call BAR_fnc_ms;
        // Extra endpoint at the destruction instant; regular 10Hz motion continues
        // on the wreck (the entity scan includes dead vehicles).
        private _dir=(vectorDir _vehicle) apply {round (_x*10000)};
        private _row=["rm",_t,_id]+((getPosASL _vehicle) apply {round (_x*100)})+
            ((velocity _vehicle) apply {round (_x*100)})+_dir+
            ((vectorUp _vehicle) apply {round (_x*10000)})+_dir+
            [-1,-1,1000]+_dir+[1000,1000]+((getPosWorld _vehicle) apply {round (_x*100)})+
            [round (_vehicle getSoundController "rpm"),round ((_vehicle getSoundController "thrust")*1000)];
        private _visual=[_vehicle] call BAR_fnc_richVisual; _visual set [0,false];
        private _appearance=[_t,_id,0,_visual] call BAR_fnc_richFragments;
        private _damage=[_t,_id,2,getAllHitPointsDamage _vehicle] call BAR_fnc_richFragments;
        // A remote state envelope must contain exactly one complete revision.
        // Keep one timestamp, ordered delivery and the existing per-envelope retry path.
        if (isServer) then {
            [_vehicle,[_row]+_appearance+_damage] call BAR_fnc_richPush;
        } else {
            {
                if (_x isNotEqualTo []) then {[_vehicle,_x] call BAR_fnc_richPush};
            } forEach [[_row],_appearance,_damage];
        };
        _vehicle setVariable ["BAR_damageDirty",true];
    }];
};
// The playback rebuilds the rope itself, so record only the relation and its length.
// RopeAttach and RopeBreak fire on the machine that owns the helicopter. An engine
// sling load uses four ropes, so the pair is recorded once per attach and detach.
BAR_fnc_slingRow = {
    params ["_heli","_cargo","_rope","_attached"];
    if (isNil "BAR_running" || {!BAR_running} || {isNil "BAR_startTime"} || {isNil "BAR_fnc_richPush"}) exitWith {};
    if (isNull _heli || {isNull _cargo} || {_cargo isKindOf "CAManBase"} || {!local _heli}) exitWith {};
    private _heliId=_heli getVariable ["BAR_id",-1];
    private _cargoId=_cargo getVariable ["BAR_id",-1];
    if (_heliId<0 || {_cargoId<0}) exitWith {};
    if (isNil "BAR_slingPairs") then {BAR_slingPairs=createHashMap;};
    private _pair=format ["%1:%2",_heliId,_cargoId];
    private _was=BAR_slingPairs getOrDefault [_pair,false];
    private _emit=false;
    if (_attached) then {
        if (!_was) then {BAR_slingPairs set [_pair,true]; _emit=true;};
    } else {
        // A break of one rope leaves the cargo attached by the others.
        if (_was && {((ropeAttachedObjects _heli) findIf {_x isEqualTo _cargo}) < 0}) then {BAR_slingPairs set [_pair,false]; _emit=true;};
    };
    if (!_emit) exitWith {};
    private _length=if (_attached) then {round (ropeLength _rope)} else {-1};
    [_heli,[["sling",call BAR_fnc_ms,_heliId,_cargoId,_length]]] call BAR_fnc_richPush;
};
BAR_fnc_observeSling = {
    params ["_o"];
    if (_o isKindOf "CAManBase" || {_o getVariable ["BAR_slingObserver",false]}) exitWith {};
    _o setVariable ["BAR_slingObserver",true];
    _o addEventHandler ["RopeAttach",{params ["_heli","_rope","_cargo"]; [_heli,_cargo,_rope,true] call BAR_fnc_slingRow;}];
    _o addEventHandler ["RopeBreak",{params ["_heli","_rope","_cargo"]; [_heli,_cargo,_rope,false] call BAR_fnc_slingRow;}];
};
