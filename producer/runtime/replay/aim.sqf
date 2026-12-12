// Recorded animation owns posture. Do not let idle AI movement lower a raised rifle.
BRP_fnc_aimPose={
    params ["_o","_weapon","_eye"];
    if (_o getVariable ["BRP_driverAimDisabled",false] || {_o getVariable ["BRP_dead",false]}) exitWith {};
    // Recorded gaze can diverge in pitch alone and remains valid with the weapon stowed.
    if (!(_o getVariable ["BR105_active",false]) && {vectorMagnitude _eye>0.5}) then {
        _o setVariable ["BRP_eyeDirection",_eye];
        _o lookAt (ASLToAGL ((eyePos _o) vectorAdd ((vectorNormalized _eye) vectorMultiply 2)));
        _o setVariable ["BRP_headOverride",true];
    } else {
        if (_o getVariable ["BRP_headOverride",false]) then {_o lookAt objNull; _o setVariable ["BRP_headOverride",false]};
    };
    if (vectorMagnitude _weapon<0.01) exitWith {};
    _weapon=vectorNormalized _weapon;
    if (!(_o getVariable ["BRP_positionAimReady",false])) then {
        // Keep recorded posture in control while allowing procedural head aim.
        _o disableAI "MOVE"; _o disableAI "TARGET"; _o enableAI "WEAPONAIM";
        _o disableAI "PATH"; _o disableAI "AUTOTARGET"; _o disableAI "FSM";
        _o disableAI "AUTOCOMBAT"; _o disableAI "FIREWEAPON";
        _o doTarget objNull;
        _o setVariable ["BRP_positionAimReady",true];
    };
    private _origin=eyePos _o;
    // A position command has no object target/visibility/classification dependency.
    // Keep the reference nearby so downward aiming does not request a point deep underground.
    private _point=ASLToAGL (_origin vectorAdd (_weapon vectorMultiply 2));
    _o doWatch _point;
    _o setVariable ["BRP_recordedWeaponDirection",_weapon];
};

// A replay gunner follows a local visual marker. Recorded shot events own all effects.
BRP_fnc_releaseTurretPose={
    params ["_unit"];
    private _marker=_unit getVariable ["BRP_turretMarker",objNull];
    if (isNull _marker) exitWith {};
    _unit doTarget objNull; _unit doWatch objNull;
    deleteVehicle _marker;
    _unit setVariable ["BRP_turretMarker",nil];
    _unit disableAI "MOVE"; _unit disableAI "TARGET";
    _unit setVariable ["BRP_positionAimReady",false];
};
BRP_fnc_prepareTurretPose={
    params ["_unit"];
    if ((vehicle _unit) isKindOf "Helicopter") exitWith {};
    private _marker="Sign_Sphere10cm_F" createVehicleLocal [0,0,0];
    _marker hideObject true;
    _unit setVariable ["BRP_turretMarker",_marker];
    _unit enableAI "MOVE"; _unit enableAI "TARGET"; _unit enableAI "WEAPONAIM";
    _unit setVariable ["BRP_turretReady",diag_tickTime+0.5];
};
BRP_fnc_turretPose={
    params ["_unit","_vehicle","_direction"];
    if (vectorMagnitude _direction<0.01) exitWith {};
    private _marker=_unit getVariable ["BRP_turretMarker",objNull];
    if (isNull _marker) exitWith {[_unit] call BRP_fnc_prepareTurretPose};
    _vehicle setVariable ["BRP_turretActiveUntil",diag_tickTime+0.25];
    private _ray=vectorNormalized _direction; private _length=if (_ray select 2 < -0.01) then {((getPosATL _unit select 2)+1.5)/(-(_ray select 2)) min 100 max 4} else {100}; _marker setPosASL ((eyePos _unit) vectorAdd (_ray vectorMultiply _length));
    if (diag_tickTime>=(_unit getVariable ["BRP_turretReady",0]) && {diag_tickTime>=(_unit getVariable ["BRP_turretRefresh",-1])}) then {
        _unit reveal [_marker,4]; _unit doTarget _marker; _unit doWatch _marker;
        _unit setVariable ["BRP_turretRefresh",diag_tickTime+0.05];
    };
};


