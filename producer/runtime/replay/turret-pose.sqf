// Keep the same weapon selected after a seek into an occupied gunner seat.
BR87_fnc_turretWeapon={
    params ["_vehicle","_path","_recorded"];
    private _selected=_vehicle currentWeaponTurret _path;
    private _available=_vehicle weaponsTurret _path;
    if (_recorded in _available && {_selected!=_recorded}) then {
        _vehicle selectWeaponTurret [_recorded,_path]; _selected=_recorded;
    };
    if (_selected=="") then {
        private _idx=_available findIf {(getArray (configFile >> "CfgWeapons" >> _x >> "magazines")) isNotEqualTo []};
        if (_idx>=0) then {_selected=_available select _idx; _vehicle selectWeaponTurret [_selected,_path]};
    };
    _selected
};
BR87_shotChunk=-1;
BR87_shots=createHashMap;
BR87_fnc_burstDirection={
    params ["_vehicle","_path","_normal"];
    if (_path isNotEqualTo [0]) exitWith {_normal};
    private _paths=_vehicle getVariable ["BR87_weaponPaths",[]];
    if (isNil {_vehicle getVariable "BR87_weaponPaths"}) then {
        _paths=(allTurrets [_vehicle,false]) select {(_vehicle weaponsTurret _x) isNotEqualTo []};
        _vehicle setVariable ["BR87_weaponPaths",_paths];
    };
    if (_paths isNotEqualTo [[0]]) exitWith {_normal};
    if (BR87_shotChunk!=BRP_chunk) then {
        BR87_shotChunk=BRP_chunk;BR87_shots=createHashMap;
        {
            if ((_x select 0)=="f" && {(_x select 3)=="shot"} && {count (_x param [6,[]])==3}) then {
                private _id=_x select 2;
                if (isNil {BR87_shots get _id}) then {BR87_shots set [_id,[]]};
                (BR87_shots get _id) pushBack [_x select 1,vectorNormalized (_x select 6)];
            };
        } forEach BRP_events;
    };
    private _shots=BR87_shots getOrDefault [_vehicle getVariable ["BRP_id",-1],[]];
    if (_shots isEqualTo []) exitWith {_normal};
    private _low=0;private _high=count _shots;
    while {_low<_high} do {private _mid=floor ((_low+_high)/2);if (((_shots select _mid) select 0)<=BRP_time) then {_low=_mid+1} else {_high=_mid}};
    private _prev=_shots select ((_low-1) max 0);
    private _next=_shots select (_low min (count _shots-1));
    private _since=BRP_time-(_prev select 0);private _until=(_next select 0)-BRP_time;
    if (_since>=0) then {_vehicle setVariable ["BR87_burst",_prev]} else {_vehicle setVariable ["BR87_burst",[]]};
    if (_low>0 && {_low<count _shots} && {_since+_until<=450}) exitWith {
        private _a=_prev select 1;
        vectorNormalized (_a vectorAdd (((_next select 1) vectorDiff _a) vectorMultiply (_since/((_since+_until) max 1))))
    };
    if (_until>=0 && {_until<=650}) exitWith {_next select 1};
    if (_since>=0 && {_since<=250}) exitWith {_prev select 1};
    _normal
};
BR87_fnc_legacyTurretDirection={
    params ["_unit","_host","_path","_fallback"];
    if (count _path!=1) exitWith {_fallback};
    private _axes=_unit getVariable ["BR87_axes",[]];
    if (count _axes==0 || {((_axes select 0) isNotEqualTo [_host,_path])}) then {
        private _turrets="true" configClasses (configOf _host >> "Turrets");
        if ((_path select 0)>=count _turrets) exitWith {};
        private _cfg=_turrets select (_path select 0);
        _axes=[[_host,+_path],toLower getText (_cfg >> "body"),toLower getText (_cfg >> "gun")];
        _unit setVariable ["BR87_axes",_axes];
    };
    if (count _axes!=3) exitWith {_fallback};
    private _states=_host getVariable ["BRP_appliedPhases",createHashMap];
    private _local=vectorNormalized (_host vectorWorldToModel _fallback);
    private _yaw=(_local select 0) atan2 (_local select 1);
    private _pitch=asin ((_local select 2) max -1 min 1);
    private _body=_axes select 1;private _gun=_axes select 2;
    if (!isNil {_states get _body}) then {_yaw=-(deg (_states get _body))};
    if (!isNil {_states get _gun}) then {_pitch=deg (_states get _gun)};
    _host vectorModelToWorld [sin _yaw*cos _pitch,cos _yaw*cos _pitch,sin _pitch]
};
BR87_nativeTurretPose=BRP_fnc_turretPose;
BRP_fnc_turretPose={
    params ["_unit","_host","_direction"];
    private _path=_host unitTurret _unit;
    private _id=_unit getVariable ["BRP_id",-1];
    private _context=BRP_context getOrDefault [_id,[]];
    private _old=count _context==6 && {count ([(_context select 3) select 0] call BRP_fnc_payload)<=27};
    if (_host isKindOf "Helicopter" && {count _path>0}) exitWith {
        // One world-space aim request per seat. Do not mix model animation phases
        // with compass angles on side-facing guns.
        private _shots=BR92_bursts getOrDefault [_id,[]];
        private _lo=0; private _hi=count _shots;
        while {_lo<_hi} do {
            private _mid=floor ((_lo+_hi)/2);
            if (((_shots select _mid) select 0)<BRP_time) then {_lo=_mid+1} else {_hi=_mid};
        };
        private _weapons=_host weaponsTurret _path;
        private _sum=[0,0,0]; private _total=0;
        {
            if (_x>=0 && {_x<count _shots}) then {
                (_shots select _x) params ["_t","_weapon","_ray"];
                private _w=(1-abs (BRP_time-_t)/240) max 0;
                if (_weapon in _weapons && {_w>0}) then {_sum=_sum vectorAdd (_ray vectorMultiply _w);_total=_total+_w;};
            };
        } forEach [_lo-1,_lo];
        if (_total>0) then {
            private _weight=_total min 1;
            _direction=((vectorNormalized _direction) vectorMultiply (1-_weight)) vectorAdd ((vectorNormalized _sum) vectorMultiply _weight);
        };
        if (vectorMagnitude _direction>0.01) then {
            private _ray=vectorNormalized _direction;
            private _reach=if ((_ray select 2)< -0.01) then {(((getPosATL _unit select 2)+1)/(-(_ray select 2))) max 3 min 350} else {350};
            _host lockCameraTo [(eyePos _unit) vectorAdd (_ray vectorMultiply _reach),_path,false];
            _unit setVariable ["BR87_locked",[_host,_path]];
        };
    };
    if (_old) then {
        _direction=[_unit,_host,_path,_direction] call BR87_fnc_legacyTurretDirection;
        _direction=[_host,_path,_direction] call BR87_fnc_burstDirection;
    };
    [_unit,_host,_direction] call BR87_nativeTurretPose;
    if (count _path>0) then {
        private _point=(eyePos _unit) vectorAdd ((vectorNormalized _direction) vectorMultiply 2000);
        _host lockCameraTo [_point,_path,false];
        _unit setVariable ["BR87_locked",[_host,_path]];
    };
};
BR87_release=BRP_fnc_releaseTurretPose;
BRP_fnc_releaseTurretPose={
    params ["_unit"];
    private _lock=_unit getVariable ["BR87_locked",[]];
    if (count _lock==2) then {_lock params ["_host","_path"];if(!isNull _host)then{_host lockCameraTo [objNull,_path,false]};_unit setVariable ["BR87_locked",nil]};
    _this call BR87_release
};


