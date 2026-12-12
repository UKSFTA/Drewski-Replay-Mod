// Vehicle-only interpolation. Exact recorded knots; no frame-history position lag.
// Curve velocity is the analytic derivative of the SAME curve used for placement.
BRP_fnc_vehicleTangent={
    params ["_previous","_current","_next","_slot"];
    private _left=((_current select 1)-(_previous select 1))/1000;
    private _right=((_next select 1)-(_current select 1))/1000;
    if (_left>2) then {_left=0;}; if (_right>2) then {_right=0;};
    private _a=_previous select _slot;private _b=_current select _slot;private _c=_next select _slot;
    if (_left<=0 && {_right<=0}) exitWith {[0,0,0]};
    if (_left<=0) exitWith {(_c vectorDiff _b) vectorMultiply (1/_right)};
    if (_right<=0) exitWith {(_b vectorDiff _a) vectorMultiply (1/_left)};
    private _s0=(_b vectorDiff _a) vectorMultiply (1/_left);
    private _s1=(_c vectorDiff _b) vectorMultiply (1/_right);
    if (_slot in [4,5]) exitWith {
        // Shortest local direction changes only; rapid flips/tumbles use segment lerp.
        if ((_a vectorDotProduct _b)<0.85 || {(_b vectorDotProduct _c)<0.85}) then {[0,0,0]} else {
            ((_s0 vectorMultiply _right) vectorAdd (_s1 vectorMultiply _left)) vectorMultiply (1/(_left+_right))
        }
    };
    private _out=[];
    for "_axis" from 0 to 2 do {
        private _x=_s0 select _axis;private _y=_s1 select _axis;
        private _w0=2*_right+_left;private _w1=_right+2*_left;
        _out pushBack (if (_x*_y<=0) then {0} else {(_w0+_w1)/(_w0/_x+_w1/_y)});
    };
    _out
};
BRP_fnc_vehicleHermite={
    params ["_a","_b","_m0","_m1","_f","_dt"];
    private _f2=_f*_f;private _f3=_f2*_f;
    private _delta=_b vectorDiff _a;
    private _p=_a vectorAdd (_delta vectorMultiply (-2*_f3+3*_f2)) vectorAdd (_m0 vectorMultiply ((_f3-2*_f2+_f)*_dt)) vectorAdd (_m1 vectorMultiply ((_f3-_f2)*_dt));
    private _v=(_delta vectorMultiply ((-6*_f2+6*_f)/_dt)) vectorAdd (_m0 vectorMultiply (3*_f2-4*_f+1)) vectorAdd (_m1 vectorMultiply (3*_f2-2*_f));
    [_p,_v]
};
BRP_fnc_vehicleCurve={
    params ["_o","_samples","_index","_f","_gap"];
    private _a=_samples select _index;private _b=_samples select ((_index+1) min (count _samples-1));
    private _world=count _a>=12 && {count _b>=12};private _slot=[3, 11] select (_world);
    private _p0=_a select _slot;private _p1=_b select _slot;
    // Never bridge a missing interval, duplicate timestamp, or recorded teleport.
    private _dt=_gap/1000;
    private _expected=(vectorMagnitude (_a select 6)) max (vectorMagnitude (_b select 6));
    private _jump=(_p0 distance _p1)>((_expected*_dt*3+15) max 30);
    if (_gap<=0 || {_gap>2000} || {_jump}) exitWith {
        _o setVariable ["BRP_vehicleCurve",[]];
        [_p0,[0,0,0],_a select 4,_a select 5,_world]
    };
    private _cache=_o getVariable ["BRP_vehicleCurve",[]];
    if (count _cache!=15 || {(_cache select 0)!=(_a select 1)} || {(_cache select 1)!=(_b select 1)} || {(_cache select 2)!=_slot}) then {
        private _before=_samples select ((_index-1) max 0);private _after=_samples select ((_index+2) min (count _samples-1));
        if (count _before<=_slot) then {_before=_a;};if (count _after<=_slot) then {_after=_b;};
        private _m0=[_before,_a,_b,_slot] call BRP_fnc_vehicleTangent;
        private _m1=[_a,_b,_after,_slot] call BRP_fnc_vehicleTangent;
        private _d0=[_before,_a,_b,4] call BRP_fnc_vehicleTangent;private _d1=[_a,_b,_after,4] call BRP_fnc_vehicleTangent;
        private _u0=[_before,_a,_b,5] call BRP_fnc_vehicleTangent;private _u1=[_a,_b,_after,5] call BRP_fnc_vehicleTangent;
        // The last look-ahead knot can lack its following neighbour at a chunk edge.
        // Reuse its previously emitted tangent when safe, avoiding a boundary reset.
        if (count _cache==15 && {(_cache select 1)==(_a select 1)} && {(_cache select 2)==_slot}) then {
            private _old=_cache select 6;private _slope=(_p1 vectorDiff _p0) vectorMultiply (1/_dt);private _safe=true;
            for "_axis" from 0 to 2 do {if ((_old select _axis)*(_slope select _axis)<0 || {abs (_old select _axis)>3*abs (_slope select _axis)+0.0001}) then {_safe=false;};};
            if (_safe) then {_m0=+_old;};
            _d0=+(_cache select 10);_u0=+(_cache select 14);
        };
        _cache=[_a select 1,_b select 1,_slot,_p0,_p1,_m0,_m1,_a select 4,_b select 4,_d0,_d1,_a select 5,_b select 5,_u0,_u1];
        _o setVariable ["BRP_vehicleCurve",_cache];
    };
    private _path=[_p0,_p1,_cache select 5,_cache select 6,_f,_dt] call BRP_fnc_vehicleHermite;
    private _dir=([_cache select 7,_cache select 8,_cache select 9,_cache select 10,_f,_dt] call BRP_fnc_vehicleHermite) select 0;
    private _up=([_cache select 11,_cache select 12,_cache select 13,_cache select 14,_f,_dt] call BRP_fnc_vehicleHermite) select 0;
    if (((_a select 4) vectorDotProduct (_b select 4))<0.85 || {((_a select 5) vectorDotProduct (_b select 5))<0.85}) then {
        _dir=(_a select 4) vectorAdd (((_b select 4) vectorDiff (_a select 4)) vectorMultiply _f);
        _up=(_a select 5) vectorAdd (((_b select 5) vectorDiff (_a select 5)) vectorMultiply _f);
    };
    if (vectorMagnitude _dir<0.01) then {_dir=_a select 4;};_dir=vectorNormalized _dir;
    private _right=_dir vectorCrossProduct _up;
    if (vectorMagnitude _right>0.01) then {_up=vectorNormalized (_right vectorCrossProduct _dir);} else {_up=_a select 5;};
    [_path select 0,_path select 1,_dir,_up,_world]
};

// Optional causal cinematic smoothing. Exact mode retains the recorded curve.
// Window is 95% settling time in replay seconds, not display frames (FPS independent).
BRP_vehicleFilterMode=0;
BRP_fnc_vehicleFilter={
    params ["_o","_curve","_gap"];
    private _window=[0,0.2,0.5,1] select BRP_vehicleFilterMode;
    private _old=_o getVariable ["BRP_vehicleFilterState",[]];
    private _dt=if (count _old==4) then {(BRP_time-(_old select 0))/1000} else {-1};
    private _goal=_curve select 0;
    private _reset=_dt<0 || {_dt>0.5} || {_gap<=0} || {_gap>2000} || {_o getVariable ["BRP_dead",false]};
    if (!_reset && {count _old==4}) then {_reset=(_goal distance ((_old select 2) select 0))>(((vectorMagnitude (_curve select 1))*(_dt max 0)*3+15) max 30);};
    if (_reset) exitWith {_o setVariable ["BRP_vehicleFilterState",[BRP_time,+_curve,+_curve,_window/3]];_curve};
    if (_dt<=0) exitWith {_old select 1};
    private _tau=(_old select 3)+(_window/3-(_old select 3))*(1-exp (-_dt/0.25));
    private _out=+_curve;
    if (_tau>0.001) then {
        private _previous=_old select 1;private _previousGoal=(_old select 2) select 0;
        private _velocity=(_goal vectorDiff _previousGoal) vectorMultiply (1/_dt);
        private _e=exp (-_dt/_tau);
        // Exact first-order response to a linearly moving target, including its derivative.
        private _offset=((_previous select 0) vectorDiff _previousGoal) vectorAdd (_velocity vectorMultiply _tau);
        private _position=(_goal vectorDiff (_velocity vectorMultiply _tau)) vectorAdd (_offset vectorMultiply _e);
        _out set [0,_position];_out set [1,(_goal vectorDiff _position) vectorMultiply (1/_tau)];
        private _d=vectorNormalized (((_previous select 2) vectorMultiply _e) vectorAdd ((_curve select 2) vectorMultiply (1-_e)));
        private _u=vectorNormalized (((_previous select 3) vectorMultiply _e) vectorAdd ((_curve select 3) vectorMultiply (1-_e)));
        private _right=_d vectorCrossProduct _u;
        if (vectorMagnitude _right>0.01) then {_out set [2,_d];_out set [3,vectorNormalized (_right vectorCrossProduct _d)];};
    };
    _o setVariable ["BRP_vehicleFilterState",[BRP_time,+_out,+_curve,_tau]];
    _out
};
