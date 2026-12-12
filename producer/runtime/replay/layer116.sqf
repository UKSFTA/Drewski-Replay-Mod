// The native asset and gesture are evaluated at the same replay clock.
// Studio camera, world transforms, speed control and the original action
// gestures stay under the replay's usual transport and timing rules.
BR116_fullPose=BRP_fnc_animate;
BR117_pages=createHashMap;
BR117_fnc_loadMoves={
    params ["_g"];
    if (_g<0 || {_g>=BRP_bakeGroups}) exitWith {};
    if(isNil {BR117_pages get _g}) then {
        BR117_pages set [_g,createHashMapFromArray (parseSimpleArray ([format ["moves\%1.sqf",_g]] call BR116_fnc_readPage))];
    };
};

BR116_fnc_lastRow={
    params ["_rows","_time"];
    private _low=0;
    private _high=count _rows;
    while {_low<_high} do {
        private _mid=floor ((_high+_low)/2);
        if ((_rows select _mid select 0)<=_time) then {_low=_mid+1} else {_high=_mid};
    };
    _low-1
};

BR116_fnc_nativePhase={
    params ["_row","_time"];
    _row params ["_start","","","_duration","_loop","_knots"];
    if (_duration<=50) exitWith {0};
    private _phase=(_time-_start)/_duration;
    if (count _knots>0) then {
        private _k=[_knots,_time] call BR116_fnc_lastRow;
        private _left=_knots select (_k max 0);
        private _right=_knots select ((_k+1) min ((count _knots)-1));
        _phase=_left select 1;
        if ((_right select 0)==(_left select 0)) then {
            _phase=_phase+(_time-(_left select 0))/_duration*(_left select 2);
        } else {
            private _delta=(_right select 1)-_phase;
            if (_loop && {_delta< -0.5}) then {_delta=_delta+1};
            _phase=_phase+_delta*(((_time-(_left select 0))/((_right select 0)-(_left select 0))) max 0 min 1);
        };
    };
    if (_loop) then {((_phase mod 1)+1) mod 1} else {_phase max 0 min 1}
};

BR116_fnc_nativeBody={
    params ["_actor","_rows","_index","_time",["_depth",0],["_incoming",1],["_slot",0]];
    private _cur=_rows select _index;
    private _weight=1;
    if (_index>0 && {_depth<5}) then {
        private _last=_rows select (_index-1);
        private _age=_time-(_cur select 0);
        private _span=[245, 320] select (((_cur select 6) find "_amov")>=0 || {((_last select 6) find "_amov")>=0});
        if (_age<_span && {abs ((_last select 1)-(_cur select 0))<=1}) then {
            private _u=(_age/_span) max 0 min 1;
            private _w=_u*_u*(3-2*_u);
            _weight=_incoming*_w;
            private _prevWeight=if (_incoming>=1) then {1} else {_incoming*(1-_w)/((1-_weight) max 0.000001)};
            [_actor,_rows,_index-1,_time,_depth+1,_prevWeight,_slot] call BR116_fnc_nativeBody;
        };
    };
    if (_weight==1) then {_weight=_incoming};
    private _name=_cur select 2;
    if (_slot>0) then {_name=_name+"S"+str _slot};
    _actor switchMove [_name,[_cur,_time] call BR116_fnc_nativePhase,_weight,false];
};

BRP_fnc_animate={
    params ["_actor","_a","_b","_fraction"];
    private _id=_actor getVariable ["BRP_id",-1];
    private _g=(floor (BRP_time/240000)) min (BRP_bakeGroups-1);
    [_g] call BR117_fnc_loadMoves;
    private _track=(BR117_pages get _g) getOrDefault [_id,[]];
    if (!isNil "BR116_layerIds" && {!(_id in BR116_layerIds)}) then {_track=[];};
    if (_track isEqualTo [] || {!isNull objectParent _actor} || {_actor getVariable ["BRP_dead",false]}) exitWith {if (_actor getVariable ["BR116_active",false]) then {_actor switchGesture ["",0,1,false];_actor setVariable ["BR116_active",false];_actor setVariable ["BR105_active",false];};_this call BR116_fullPose};
    _track params ["_moves","_gestures"];
    private _bodyTime=[_actor,BRP_time] call BR112_fnc_stanceTime;
    private _mi=[_moves,_bodyTime] call BR116_fnc_lastRow;
    private _gi=[_gestures,_bodyTime] call BR116_fnc_lastRow;
    if (_mi<0 || {_gi<0} || {_bodyTime>(_moves select _mi select 1)} || {_bodyTime>(_gestures select _gi select 1)}) exitWith {
        if (_actor getVariable ["BR116_active",false]) then {_actor switchGesture ["",0,1,false];_actor setVariable ["BR116_active",false];_actor setVariable ["BR105_active",false];};
        _this call BR116_fullPose
    };
    _actor setVariable ["BR116_active",true];
    _actor setVariable ["BR105_active",true];
    if (missionNamespace getVariable ["BR116_windowed",false]) then {
        private _weights=[1,4,6,4,1];
        private _sample=_bodyTime;
        if (missionNamespace getVariable ["BR116_grid",false]) then {
            private _phase=(_bodyTime*30/1000) mod 1;
            _sample=_bodyTime-_phase*(1000/30);
            _weights=[1-_phase,4-3*_phase,6-2*_phase,4+2*_phase,1+3*_phase,_phase];
        };
        private _total=0;
        for "_i" from 0 to (count _weights-1) do {
            private _time=_sample+(_i-2)*(1000/30);
            private _index=[_moves,_time] call BR116_fnc_lastRow;
            if (_index>=0 && {_time<(_moves select _index select 1)} && {(_weights select _i)>0.0001}) then {
                private _w=_weights select _i;
                _total=_total+_w;
                [_actor,_moves,_index,_time,0,_w/_total,_i] call BR116_fnc_nativeBody;
            };
        };
    } else {[_actor,_moves,_mi,_bodyTime] call BR116_fnc_nativeBody;};
    private _running=BRP_playing && {!BRP_loading || {BRP_streaming}};
    _actor setAnimSpeedCoef ([0, BRP_rate] select (_running));
    private _gesture=toLower (_actor getVariable ["BRP_gesture",""]);
    private _ordinary=_gesture in ["","<none>"] || {_gesture find "_player">=0};
    if (_ordinary) then {
        (_gestures select _gi) params ["_lo","_hi","_name",["_start",-1],["_end",-1]]; if (_start<0) then {_start=_lo;_end=_hi;};
        _actor switchGesture [_name,((_bodyTime-_start)/((_end-_start) max 1)) max 0 min 1,1,false];
    };
    private _movesName=_actor getVariable ["BRP_moves","CfgMovesMaleSdr"];
    private _body=_actor getVariable ["BRP_animation",""];
    private _start=_actor getVariable ["BRP_animationStart",BRP_time];
    private _speedA=(_a param [8,[-1,-1,1]]) select 2;
    private _speedB=(_b param [8,[-1,-1,_speedA]]) select 2;
    private _speed=_speedA+(_speedB-_speedA)*_fraction;
    _actor setVariable ["BRP_appliedAnimation",_body];
    _actor setVariable ["BRP_lastBodyPhase",[_actor,_body,0,_movesName,_start,_a,_b,_fraction] call BRP_fnc_posePhase];
    // The body came from the baked page this frame, so the phase was read from
    // the recording rather than chosen by the engine's own clock.
    [_actor,false] call BRP_fnc_countPose;
    _actor setVariable ["BRP_nativeTransition",[]];
    _actor setVariable ["BRP_phaseHandoff",[]];
    _actor setVariable ["BR96_controller",nil];
    // Read by name in BRP_fnc_gesturePose (animation.sqf) through the shared
    // local scope of a call chain: true keeps the gesture set above, because an
    // absent or false value makes that function clear it again.
    private _BR96ownsGesture=_ordinary;
    [_actor,_a,_b,_fraction,_movesName,false,toLower _body,_speed] call BRP_fnc_gesturePose;
    [_actor,false] call BRP_fnc_magazinePose;
};
