// Native transition graph owns the body briefly; recorded phase owns steady clips.
// Calling switchMove during this interval would discard the graph every frame.
BRP_transitionWarnings=createHashMap;
BRP_fnc_authoredTransition={
    params ["_name"];
    private _s=toLower _name;
    // Do not mistake lean-loop suffixes such as _right for transition clips.
    (_s find "_amov">=0) || {_s find "_aadj">=0}
};
BRP_fnc_postureClip={
    params ["_name"];
    private _s=toLower _name;
    (_s find "amov"==0) || {_s find "aadj"==0}
};
BRP_fnc_transitionBody={
    params ["_o","_anim","_mounted"];
    private _previous=_o getVariable ["BRP_appliedAnimation",""];
    private _active=_o getVariable ["BRP_nativeTransition",[]];
    // These are actual RTM clips of raising/lowering, drawing a weapon, stance
    // changes or entering/exiting a lean, not requests to find a graph path.
    // Evaluate their recorded phase every frame, just like a reload or climb.
    if ([_anim] call BRP_fnc_authoredTransition) exitWith {
        _o setVariable ["BRP_nativeTransition",[]];
        _o setVariable ["BRP_phaseHandoff",[]]; false
    };
    if (_mounted || {BRP_loading}) exitWith {
        _o setVariable ["BRP_nativeTransition",[]];
        _o setVariable ["BRP_phaseHandoff",[]]; false
    };
    if (_anim!=_previous) then {
        private _eligible=BRP_playing && {[_anim] call BRP_fnc_postureClip} && {[_previous] call BRP_fnc_postureClip} && {!([_previous] call BRP_fnc_authoredTransition)};
        if (_eligible) then {
            // One request per recorded state change. A rapid A/D reversal replaces
            // the native queue from its current pose; it never reinstates an old pose.
            // Captured intermediate nodes may already have been reached by the
            // native graph. Re-requesting them restarts the queue at capture cadence.
            if (toLower animationState _o!=toLower _anim) then {
                _o playMoveNow _anim;
                BRP_poseStats set [4,(BRP_poseStats select 4)+1];
            };
            _active=[_anim,BRP_time,-1,_previous];
            _o setVariable ["BRP_nativeTransition",_active];
            _o setVariable ["BRP_phaseHandoff",[]];
        } else {
            _active=[]; _o setVariable ["BRP_nativeTransition",[]];
            _o setVariable ["BRP_phaseHandoff",[]];
        };
    };
    if (count _active==0) exitWith {false};
    // Pausing keeps the current graph pose; actors.sqf freezes simulation afterward.
    if (!BRP_playing) exitWith {true};
    private _target=toLower animationState _o==toLower _anim;
    private _settled=_active select 2;
    if (_target) then {
        if (_settled<0) then {_settled=BRP_time; _active set [2,_settled];};
    } else {_settled=-1; _active set [2,-1];};
    // The hold exists to blend the graph, not to own the clock. A displayed
    // progress that has not moved for 250 ms means the engine's clock is not
    // following the recording, so the recorded phase takes the body back
    // instead of the position advancing while the clip stands still.
    private _stalled=false;
    if (_target) then {
        private _now=_o getUnitMovesInfo 0;
        private _progress=_o getVariable ["BRP_nativeProgress",[]];
        if (count _progress==2 && {abs (_now-(_progress select 0))<0.00001} && {BRP_time-(_progress select 1)>=250}) then {_stalled=true;};
        if (count _progress!=2 || {abs (_now-(_progress select 0))>=0.00001}) then {_o setVariable ["BRP_nativeProgress",[_now,BRP_time]];};
    };
    // As soon as the graph has blended to the destination, resume frame poses.
    // The old extra 180 ms deliberately left legs on the coarse simulation clock.
    private _done=_target && {(_o getUnitMovesInfo 3)>=0.98};
    private _expired=BRP_time-(_active select 1)>1500;
    if (!_done && {!_expired} && {!_stalled}) exitWith {true};
    if (_target && {!_stalled}) then {
        // Ease the residual phase difference away after the native transition;
        // don't jump from its final frame straight to the recorded walk-cycle phase.
        _o setVariable ["BRP_phaseHandoff",[_o getUnitMovesInfo 0,BRP_time]];
    } else {
        if (_target) then {
            // A stalled clip has no residual to ease: it is not moving, so the
            // recorded phase resumes it now instead of catching up over 3 s.
            _o setVariable ["BRP_phaseHandoff",[]];
        } else {
            private _key=(_active select 3)+":"+_anim;
            if (isNil {BRP_transitionWarnings get _key}) then {
                diag_log format ["Drewski Replay Mod native transition unavailable: %1 -> %2; recorded pose fallback",_active select 3,_anim];
                BRP_transitionWarnings set [_key,true];
            };
        };
    };
    _o setVariable ["BRP_nativeProgress",nil];
    _o setVariable ["BRP_nativeTransition",[]]; false
};
