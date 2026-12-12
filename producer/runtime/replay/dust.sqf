// Vehicle dust prefers the class's own leftDustEffects and rightDustEffects
// arrays, then the engine's CfgDustEffectsCar and CfgDustEffectsTank tables by
// entity type. Those tables and arrays name CfgCloudlets wrappers (LDustEffects,
// LDirtEffectsBig, ...), whose children name the particle class. A mod that
// customises its dust declares the arrays on its own class, so reading them
// respects the mod without naming it.
BRP_dust=true; BRP_dustSources=[]; BRP_dustState=createHashMap; BRP_dustPairs=createHashMap;
BRP_dustVehicle=createHashMap;
BRP_dustWarned=false;
BRP_fnc_dustType={
    params ["_wrapper"];
    private _cfg=configFile >> "CfgCloudlets" >> _wrapper;
    if (!isClass _cfg) exitWith {""};
    // Prefer the lowest quality variant: fewer particles per emitter.
    private _best=""; private _quality=1000;
    {
        if (toLower getText (_x >> "simulation")=="particles") then {
            private _type=getText (_x >> "type");
            private _level=getNumber (_x >> "qualityLevel");
            if (_type!="" && {isClass (configFile >> "CfgCloudlets" >> _type)} && {_level<_quality}) then {
                _best=_type; _quality=_level;
            };
        };
    } forEach configProperties [_cfg,"isClass _x",true];
    _best
};
BRP_fnc_dustPair={
    params ["_table","_surface"];
    private _key=_table+"|"+_surface;
    private _cached=BRP_dustPairs getOrDefault [_key,[]];
    if (count _cached>0) exitWith {_cached};
    private _base=configFile >> _table;
    if (!isClass _base) exitWith {[]};
    private _pair=[];
    {
        private _side=_base >> _x;
        private _entry=_side >> _surface;
        // An unknown surface falls back the same way the engine does.
        if (!isArray _entry) then {_entry=_side >> "Default";};
        private _wrappers=if (isArray _entry) then {getArray _entry} else {[]};
        _pair pushBack (if (_wrappers isNotEqualTo []) then {[_wrappers select 0] call BRP_fnc_dustType} else {""});
    } forEach ["Left","Right"];
    if ((_pair select 0)!="" || {(_pair select 1)!=""}) then {BRP_dustPairs set [_key,_pair];};
    _pair
};
BRP_fnc_dustVehiclePair={
    params ["_vehicle","_surface"];
    private _class=typeOf _vehicle;
    private _arrays=BRP_dustVehicle getOrDefault [_class,[]];
    if (count _arrays==0) then {
        private _cfg=configOf _vehicle;
        // configOf resolves inherited arrays, so a mod's own class wins.
        private _read={
            params ["_classCfg","_key"];
            private _map=createHashMap;
            if (isArray (_classCfg >> _key)) then {
                {
                    // The engine takes the first entry for a surface.
                    private _entryKey=toLower (_x select 0);
                    if (count _x>=2 && {!(_entryKey in _map)}) then {_map set [_entryKey,_x select 1];};
                } forEach getArray (_classCfg >> _key);
            };
            _map
        };
        _arrays=[[_cfg,"leftDustEffects"] call _read,[_cfg,"rightDustEffects"] call _read];
        BRP_dustVehicle set [_class,_arrays];
    };
    private _left=_arrays select 0;
    private _right=_arrays select 1;
    // Neither array declared: the caller keeps the engine table path.
    if (count _left==0 && {count _right==0}) exitWith {[]};
    _surface=toLower _surface;
    // An unmatched surface falls back to Default, as the engine does.
    private _pick={
        params ["_map","_lookup"];
        private _wrapper=_map getOrDefault [_lookup,""];
        if (_wrapper=="") then {_wrapper=_map getOrDefault ["default",""];};
        if (_wrapper!="") then {[_wrapper] call BRP_fnc_dustType} else {""}
    };
    [[_left,_surface] call _pick,[_right,_surface] call _pick]
};
// Rear contact point from the engine memory point when it is a selection,
// otherwise from the model bounding box.
BRP_fnc_dustPoint={
    params ["_vehicle","_side"];
    private _name=if (_side=="Left") then {"dustbackleft"} else {"dustbackright"};
    private _point=_vehicle selectionPosition _name;
    if (_point isEqualTo [0,0,0]) then {
        private _box=boundingBoxReal _vehicle;
        private _low=_box select 0; private _high=_box select 1;
        private _y=if (_side=="Left") then {_low select 1} else {_high select 1};
        _point=[(_low select 0),_y,(_low select 2)];
    };
    ATLToASL (_vehicle modelToWorldVisual _point)
};
BRP_fnc_dustFrame={
    if (!BRP_dust || {!BRP_playing}) exitWith {};
    if (!isClass (configFile >> "CfgDustEffectsCar") && {!isClass (configFile >> "CfgDustEffectsTank")}) exitWith {
        BRP_dust=false;
        if (!BRP_dustWarned) then {BRP_dustWarned=true; diag_log "DREWSKI_DUST|no CfgDustEffectsCar or CfgDustEffectsTank";};
    };
    BRP_dustSources=BRP_dustSources select {if (diag_tickTime>=(_x select 1)) then {deleteVehicle (_x select 0);false} else {true}};
    private _camera=getPosASL BRP_camera;
    {
        private _vehicle=_y;
        if (!isNull _vehicle && {_vehicle isKindOf "LandVehicle"}) then {
            private _now=getPosASL _vehicle;
            private _state=BRP_dustState getOrDefault [_x,[]];
            private _speed=0;
            if (count _state==2) then {
                private _dt=(BRP_time-(_state select 1))/1000;
                if (_dt>0) then {_speed=(vectorMagnitude (_now vectorDiff (_state select 0)))/_dt;};
            };
            // A slow or held vehicle makes no dust, and the throttle retires it.
            if (_speed>5 && {_now distance _camera<400}) then {
                BRP_dustState set [_x,[_now,BRP_time]];
                if (count BRP_dustSources<8 && {(BRP_time-(_state param [1,-1e9]))>=300}) then {
                    private _surface=surfaceType (ASLToAGL _now);
                    if (_surface select [0,1]=="#" && {count _surface>1}) then {_surface=_surface select [1];};
                    private _table=if (_vehicle isKindOf "Tank") then {"CfgDustEffectsTank"} else {"CfgDustEffectsCar"};
                    private _pair=[_vehicle,_surface] call BRP_fnc_dustVehiclePair;
                    if (_pair isEqualTo []) then {_pair=[_table,_surface] call BRP_fnc_dustPair;};
                    for "_side" from 0 to 1 do {
                        private _type=_pair select _side;
                        if (_type!="" && {count BRP_dustSources<8}) then {
                            private _pos=[_vehicle,["Left","Right"] select _side] call BRP_fnc_dustPoint;
                            private _ps="#particlesource" createVehicleLocal (ASLToAGL _pos);
                            if (!isNull _ps) then {
                                _ps setParticleClass _type;
                                _ps setParticleFire [0,0,0];
                                BRP_dustSources pushBack [_ps,diag_tickTime+0.6];
                            };
                        };
                    };
                };
            } else {
                BRP_dustState set [_x,[_now,BRP_time]];
            };
        };
    } forEach BRP_actors;
};
BRP_fnc_clearDust={
    {deleteVehicle (_x select 0);} forEach BRP_dustSources;
    BRP_dustSources=[]; BRP_dustState=createHashMap;
};
