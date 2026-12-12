// Replay-time interpolation, independent of capture and display frame rates.
BRP_fnc_smoothPosition={
    params ["_a","_b","_f","_gap",["_slot",3]];
    private _p0=_a select _slot; private _p1=_b select _slot;
    if (_gap<=0 || {_gap>2000} || {_p0 isEqualTo _p1}) exitWith {+_p0};
    private _dt=_gap/1000;
    private _v0=_a select 6; private _v1=_b select 6;
    private _f2=_f*_f; private _f3=_f2*_f;
    private _out=[];
    for "_axis" from 0 to 2 do {
        private _x0=_p0 select _axis; private _x1=_p1 select _axis;
        private _slope=(_x1-_x0)/_dt;
        // Limit tangents at stops/reversals; do not invent excursions between samples.
        private _m0=(_v0 select _axis); private _m1=(_v1 select _axis);
        if (_m0*_slope<=0) then {_m0=0;}; if (_m1*_slope<=0) then {_m1=0;};
        private _limit=3*abs _slope;
        _m0=(_m0 max (-_limit)) min _limit; _m1=(_m1 max (-_limit)) min _limit;
        private _value=_x0+((-2*_f3+3*_f2)*(_x1-_x0)+(_f3-2*_f2+_f)*_dt*_m0+(_f3-_f2)*_dt*_m1);
        _out pushBack ((_value max (_x0 min _x1)) min (_x0 max _x1));
    };
    _out
};
BRP_fnc_placeActor={
    params ["_o","_a","_b","_f","_gap","_dir","_up"];
    if (isNull _o) exitWith {};
    private _world=(count _a>=12 && {count _b>=12});
    private _curve=if (_o isKindOf "CAManBase") then {[]} else {_o getVariable ["BRP_vehiclePose",[]]};
    private _pos=if (count _curve==5) then {+(_curve select 0)} else {[_a,_b,_f,_gap,[3, 11] select (_world)] call BRP_fnc_smoothPosition};
    if (!_world) then {_pos=[_pos] call BRP_fnc_worldPosition;};
    if ((!(_o isKindOf "CAManBase") && {!(_o getVariable ["BRP_nativePower",false])}) || {isNil {_o getVariable "BRP_originOffset"} && {!_world}}) then {_o setVectorDirAndUp [_dir,_up];};
    if (!_world) then {
        // Old captures lack model-origin coordinates. Keep one stable model-space
        // offset rather than feeding animated getPosASL back into placement each frame.
        private _offset=_o getVariable ["BRP_originOffset",[]];
        if (count _offset==0) then {
            private _delta=(getPosWorld _o) vectorDiff (getPosASL _o);
            private _right=_dir vectorCrossProduct _up;
            _offset=[_delta vectorDotProduct _right,_delta vectorDotProduct _dir,_delta vectorDotProduct _up];
            _o setVariable ["BRP_originOffset",_offset];
        };
        private _right=_dir vectorCrossProduct _up;
        _pos=_pos vectorAdd ((_right vectorMultiply (_offset select 0)) vectorAdd ((_dir vectorMultiply (_offset select 1)) vectorAdd (_up vectorMultiply (_offset select 2))));
        // Optional old-capture approximation for near-ground cars, never aircraft/boats.
        // New captures bypass this and use recorded model origins directly.
        if (missionNamespace getVariable ["BRP_legacyGroundSupport",true] && {_o isKindOf "Car"} && {(_up select 2)>0.9}) then {
            private _raw=[_a,_b,_f,_gap] call BRP_fnc_smoothPosition;
            _raw=[_raw] call BRP_fnc_worldPosition;
            private _ground=getTerrainHeightASL _raw;
            if (abs ((_raw select 2)-_ground)<1.2 && {abs ((_a select 6) select 2)<0.2} && {abs ((_b select 6) select 2)<0.2}) then {
                private _bottom=_o getVariable ["BRP_bottom",1e9];
                if (_bottom==1e9) then {_bottom=((boundingBoxReal _o) select 0) select 2; _o setVariable ["BRP_bottom",_bottom];};
                _pos set [2,_ground-_bottom*(_up select 2)];
            };
        };
    };
    if (_o isKindOf "CAManBase") then {
        // One coherent transform update instead of separate teleport/direction/
        // velocity mutations during native skeletal blending. customCenter [0,0,0]
        // means model origin, preserving the existing world-coordinate placement.
        _o setVelocityTransformation [_pos,_pos,[0,0,0],[0,0,0],_dir,_dir,_up,_up,1,[0,0,0]];
        // A world-position snap also snaps a native skeletal pose to the last
        // simulation tick. Pair it with an explicitly sampled pose, or a seek.
        if ((_o getVariable ["BR105_active",false]) || {!BRP_playing} || {BRP_loading}) then {_o setPosWorld _pos};
    } else {
        if (_o getVariable ["BRP_nativePower",false]) then {
            private _v=if (call BRP_fnc_transportLive) then {(if (count _curve==5) then {_curve select 1} else {_o getVariable ["BRP_replayVelocity",[0,0,0]]}) vectorMultiply BRP_rate} else {[0,0,0]};
            _o setVariable ["BRP_powerTransform",[_pos,_v,_dir,_up]];
            _o setVelocityTransformation [_pos,_pos,_v,_v,_dir,_dir,_up,_up,1,[0,0,0]];
            _o setPosWorld _pos;
            // Position commits clear velocity. Restore it for the native powertrain.
            _o setVelocity _v;
        } else {_o setPosWorld _pos;};
    };
    private _visual=_o getVariable ["BRP_vehicleVisual",objNull];
    if (!isNull _visual) then {_visual setVectorDirAndUp [_dir,_up]; _visual setPosWorld _pos;};
    if (!(_o isKindOf "CAManBase") && {!(_o getVariable ["BRP_nativePower",false])}) then {_o setVelocity [0,0,0];};
    if (!(_o isKindOf "CAManBase") && {(_o getVariable ["BRP_loggedChunk",-2])!=BRP_chunk}) then {
        diag_log format ["Drewski Replay Mod placement t=%1 class=%2 modelOriginRecorded=%3 targetWorld=%4 actualWorld=%5 actualASL=%6 terrain=%7",BRP_time,typeOf _o,_world,_pos,getPosWorld _o,getPosASL _o,getTerrainHeightASL _pos];
        _o setVariable ["BRP_loggedChunk",BRP_chunk];
    };
};
