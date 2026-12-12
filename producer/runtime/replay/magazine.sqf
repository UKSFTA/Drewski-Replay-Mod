// Presentation-only detachable magazine bridge. Does not start another reload,
// consume spare magazines, spawn items, or replace the recorded gesture.
// Optional per-weapon overrides: [lowercase weapon class,[outPhase,inPhase]].
// [-1,-1] disables this bridge for an internal/tube-fed or incompatible weapon.
BRP_magazineTimings=createHashMap;
BRP_fnc_restoreMagazine={
    params ["_o"];
    private _saved=_o getVariable ["BRP_magazineHidden",[]];
    if (count _saved==0) exitWith {};
    _saved params ["_weapon","_muzzle","_mag","_ammo"];
    _o setVariable ["BRP_magazineHidden",[]];
    // Never overwrite a subsequently equipped magazine or re-add a dropped gun.
    if (_weapon in weapons _o) then {
        private _items=(weaponsItems _o) select {(_x select 0)==_weapon};
        if (_items isNotEqualTo [] && {((_items select 0) param [4,[]]) isEqualTo []}) then {_o addWeaponItem [_weapon,[_mag,_ammo,_muzzle],true];};
    };
};
BRP_fnc_magazinePose={
    params ["_o","_driver"];
    private _gesture=_o getVariable ["BRP_gesture",""];
    private _pose=_o getVariable ["BRP_gesturePose",[]];
    private _active=toLower _gesture find "reload">=0 && {count _pose==6} && {(_pose select 0)==_gesture} && {!_driver} && {!(_o getVariable ["BRP_dead",false])};
    if (!_active) exitWith {[_o] call BRP_fnc_restoreMagazine; _o setVariable ["BRP_magazineAttempt",[]];};
    private _weapon=currentWeapon _o;
    private _hidden=_o getVariable ["BRP_magazineHidden",[]];
    if (count _hidden>0 && {(_hidden select 0)!=_weapon}) then {[_o] call BRP_fnc_restoreMagazine;};
    // Restrict the generic bridge to primary/handgun primary muzzles. Grenade
    // launchers, launchers and thrown weapons need their own model-specific rules.
    if (_weapon=="" || {!(_weapon in [primaryWeapon _o,handgunWeapon _o])}) exitWith {[_o] call BRP_fnc_restoreMagazine;};
    private _timing=BRP_magazineTimings getOrDefault [toLower _weapon,[0.22,0.68]];
    _timing params ["_out","_in"];
    private _phase=_pose select 1;
    if (_out<0 || {_phase<_out} || {_phase>=_in}) exitWith {[_o] call BRP_fnc_restoreMagazine;};
    private _token=[_gesture,_o getVariable ["BRP_gestureStart",-1],_weapon];
    if (_token isEqualTo (_o getVariable ["BRP_magazineAttempt",[]])) exitWith {};
    _o setVariable ["BRP_magazineAttempt",_token];
    private _state=weaponState _o;
    _state params ["_w","_muzzle","_mode","_mag","_ammo"];
    if (_mag=="" || {_muzzle!=_weapon}) exitWith {};
    private _cfg=configFile >> "CfgMagazines" >> _mag;
    private _bullet=configFile >> "CfgAmmo" >> getText (_cfg >> "ammo");
    if (toLower getText (_bullet >> "simulation")!="shotbullet" || {getNumber (_cfg >> "count")<=1}) exitWith {};
    // Arma 3 2.22: remove the loaded magazine from this precise muzzle.
    _o removeWeaponItem [_muzzle,_mag];
    if (((weaponState _o) param [3,""])=="") then {
        _o setVariable ["BRP_magazineHidden",[_weapon,_muzzle,_mag,_ammo]];
    };
};
