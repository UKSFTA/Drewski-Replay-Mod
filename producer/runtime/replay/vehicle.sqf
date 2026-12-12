// Called only for explicitly tagged channels from a vehicle's recording owner.
BR109_fnc_control = {
    params ["_o","_row","_fraction"];
    _row params ["_tag","_from","_to"];
    private _name=_tag select [4];
    private _goal=_from+(_to-_from)*_fraction;
    switch (_tag select [0,4]) do {
        case "brs:": {
            if (abs ((_o animationSourcePhase "brfilmsteer0")-_goal)>0.00001) then {
                _o animateSource ["brfilmsteer0",_goal,true];
            };
        };
        case "bru:": {
            if (abs ((_o animationSourcePhase _name)-_goal)>0.0001) then {_o animateSource [_name,_goal,true]};
        };
        case "brd:": {
            private _now=_o doorPhase _name;
            if (abs (_now-_goal)<0.001) exitWith {};
            if (_goal<=0.001 || {_goal>=0.999}) then {
                _o animateDoor [_name,round _goal,true];
            } else {
                // Arma accepts only open/close targets; let its own door traverse between samples.
                if (BRP_playing) then {
                    _o setVariable ["BR109_doorUntil",diag_tickTime+0.35];
                    _o animateDoor [_name,if (_to==_from) then {parseNumber (_goal>_now)} else {parseNumber (_to>_from)}];
                };
            };
        };
        case "brg:": {
            private _pilot=driver _o;
            if (!isNull _pilot && {simulationEnabled _o} && {call BRP_fnc_transportLive}) then {
                // An AI pilot otherwise retracts its gear again on the next frame.
                private _raise=if (_from==_to) then {_goal>=0.5} else {_to>_from};
                _pilot action [if (_raise) then {"LandGearUp"} else {"LandGear"},_o];
            };
        };
    };
};

// A model channel the vehicle's own door control already moves. The layout recorder
// lists door sources in CfgVehicles; each source appears in the model together with
// its per-leaf variants, such as door_4a_source beside door_4_source.
BRP_rearDoorCache=createHashMap;
BRP_fnc_rearDoorChannels={
    params ["_o"];
    private _class=typeOf _o;
    private _cached=BRP_rearDoorCache get _class;
    if (!isNil "_cached") exitWith {_cached};
    private _sources=[];
    {
        if (toLower getText (_x >> "source")=="door") then {_sources pushBack (toLower configName _x);};
    } forEach configProperties [configOf _o >> "AnimationSources","isClass _x",true];
    private _leaves=[];
    if (_sources isEqualTo []) then {
        // No recorded door layout: keep the cargo van channels this replay has always used.
        _leaves=["door_4_source","door_4a_source","door_5_source","door_5a_source"];
    } else {
        {
            private _name=toLower _x;
            private _leaf=_name find "a_source";
            if (_leaf>=0) then {_name=(_name select [0,_leaf])+(_name select [_leaf+1]);};
            if (_name in _sources) then {_leaves pushBack (toLower _x);};
        } forEach (animationNames _o);
    };
    BRP_rearDoorCache set [_class,_leaves];
    _leaves
};
BRP_vehicleTracks=createHashMap;
BRP_fnc_vehicle = {
    params ["_id","_o","_a","_b","_f"];
    private _visual=_o;
    private _rearOpen = _o getVariable ["BR108_rearOpen",false];
    private _velocity=(_a select 6) vectorAdd (((_b select 6) vectorDiff (_a select 6)) vectorMultiply _f);
    private _gap=(_b select 1)-(_a select 1);
    if (vectorMagnitude _velocity<0.01 && {_gap>0} && {_gap<=2000}) then {_velocity=((_b select 3) vectorDiff (_a select 3)) vectorMultiply (1000/_gap);};
    private _signed=_velocity vectorDotProduct (_a select 4);
    private _driveA=_a param [12,[-1,-1]]; private _driveB=_b param [12,_driveA];
    private _rpm=(_driveA select 0)+((_driveB select 0)-(_driveA select 0))*_f;
    private _thrust=(_driveA select 1)+((_driveB select 1)-(_driveA select 1))*_f;
    _o setVariable ["BRP_drive",[_signed,vectorMagnitude _velocity,_rpm,_thrust]];
    _o setVariable ["BRP_replayVelocity",_velocity];
    [_o,_velocity] call BRP_fnc_powertrain;
    private _native=_o getVariable ["BRP_nativePower",false];
    // Model wheel bone names can be suspension translations, not rotations.
    // Preserve recorded animation values; never drive arbitrary bones with a sawtooth.
    private _track=BRP_vehicleTracks getOrDefault [_id,[[],0]];
    private _samples=_track select 0;
    if (count _samples>0) then {
        private _index=_track select 1;
        while {_index+1<count _samples && {((_samples select (_index+1)) select 0)<=BRP_time}} do {_index=_index+1;};
        _track set [1,_index];
        private _sa=_samples select _index; private _sb=_samples select ((_index+1) min (count _samples-1));
        private _dt=(_sb select 0)-(_sa select 0);
        private _fraction=if (_dt>0 && {_dt<=1000}) then {((BRP_time-(_sa select 0))/_dt) max 0 min 1} else {0};
        (_sa select 1) params ["_names","_phases"];
        // For each new interval reconcile every owned channel once. Within the
        // interval only channels with different endpoints can change again.
        private _interval=_o getVariable ["BR90_channelInterval",[]];
        private _fresh=count _interval==0 || {(_interval select 0)!=BRP_chunk} || {(_interval select 1)!=_index} || {(_interval select 2)!=_native};
        private _applied=_o getVariable "BRP_appliedPhases";
        if (isNil "_applied") then {_applied=createHashMap;};
        private _work=[];
        if (_fresh) then {
            private _next=if (((_sb select 1) select 0) isEqualTo _names) then {(_sb select 1) select 1} else {_phases};
            private _moving=[]; private _controls=[];
            private _steerChannels=_o getVariable ["BR118_steerChannels",[]];
            private _rearLeaves=[];
            if (_rearOpen) then {_rearLeaves=[_o] call BRP_fnc_rearDoorChannels;};
            if (count _steerChannels>0) then {
                // The recorded steer list orders this vehicle's wheel pivots. Read that order
                // first; the literal name is the last resort when the list names no recorded wheel.
                private _channelIndex=-1;
                {
                    private _want=toLower _x;
                    _channelIndex=_names findIf {toLower _x==_want};
                    if (_channelIndex>=0) exitWith {};
                } forEach _steerChannels;
                if (_channelIndex<0) then {_channelIndex=_names findIf {toLower _x=="steering_1_1"};};
                if (_channelIndex>=0) then {
                    _controls pushBack ["brs:steer",(_phases select _channelIndex)/10000,(_next select _channelIndex)/10000];
                };
            };
            private _externalAxes=[];
            if (_o isKindOf "Helicopter") then {
                {
                    private _path=_x; private _cfg=configOf _o; {private _children=configProperties [_cfg >> "Turrets","isClass _x",true]; _cfg=_children param [_x,configNull];} forEach _path;
                    if (!isNull (_o turretUnit _x)) then {
                        {_externalAxes pushBack (toLower getText (_cfg >> _x));} forEach ["body","gun"];
                    };
                } forEach allTurrets [_o,false];
            };
            {
                private _name=toLower _x;
                if ((_name select [0,4]) in ["brd:","bru:","brg:"]) then {
                    _controls pushBack [_name,(_phases select _forEachIndex)/10000,(_next select _forEachIndex)/10000];
                    continue;
                };
                if (_name in _steerChannels) then {continue;};
                private _ownedByEngine=_native && {(["rotor","prop","vrtule","wheel","damper","susp"] findIf {(_name find _x)>=0})>=0};
                // Every channel the vehicle's own door control drives, from its door layout.
                private _rearLeaf = _rearOpen && {_name in _rearLeaves};
                if (!_ownedByEngine && {!_rearLeaf} && {!(_name in _externalAxes)}) then {
                    private _from=(_phases select _forEachIndex)/10000;
                    private _to=(_next select _forEachIndex)/10000;
                    private _row=[_x,_from,_to];
                    _work pushBack _row;
                    if (_from!=_to && {_dt>0 && {_dt<=1000}}) then {_moving pushBack _row;};
                };
            } forEach _names;
            _o setVariable ["BR90_channelInterval",[BRP_chunk,_index,_native,_moving,_controls]];
        } else {_work=_interval select 3;};
        {
            _x params ["_name","_from","_to"];
            private _value=_from+(_to-_from)*_fraction;
            if (abs (_value-(_applied getOrDefault [_name,-1e9]))>0.0001) then {
                _visual animate [_name,_value,true]; _applied set [_name,_value];
            };
        } forEach _work;
        {[_o,_x,_fraction] call BR109_fnc_control} forEach ((_o getVariable "BR90_channelInterval") select 4);
        _o setVariable ["BRP_appliedPhases",_applied];
    };
};
