// Pose time is evaluated every display frame, never left on the 10 Hz sample clock.
BRP_clipTracks=createHashMap;
BR90_clipCache=createHashMap;
BRP_clipConfig=createHashMap;
BRP_fnc_phase={
    params ["_a","_b","_f","_loop"];
    private _delta=_b-_a;
    if (_loop && {_delta< -0.5}) then {_delta=_delta+1;};
    if (_delta<0 && {!_loop}) exitWith {_a};
    private _p=_a+_delta*_f;
    if (_loop) then {_p=_p mod 1;};
    _p max 0 min 1
};
BRP_fnc_clipAt={
    params ["_id","_t","_slot","_fallback"];
    private _track=BRP_clipTracks getOrDefault [_id,[]];
    if (count _track==0) exitWith {_fallback};
    if (count _track==1) exitWith {(_track select 0) select (_slot+1)};
    private _cache=BR90_clipCache get _id;
    if (isNil "_cache") then {_cache=createHashMap; BR90_clipCache set [_id,_cache];};
    private _hit=_cache get _t;
    if (!isNil "_hit") exitWith {_hit select (_slot+1)};
    private _lo=0; private _hi=count _track-1;
    while {_lo<_hi} do {
        private _mid=ceil ((_lo+_hi)/2);
        if (((_track select _mid) select 0)<=_t) then {_lo=_mid;} else {_hi=_mid-1;};
    };
    private _row=_track select _lo;
    if (count _cache>=12) then {_cache=createHashMap; BR90_clipCache set [_id,_cache];};
    _cache set [_t,_row];
    _row select (_slot+1)
};
BRP_fnc_phaseCurve={
    params ["_a","_b","_f","_loop","_left","_right"];
    private _delta=_b-_a;
    if (_loop && {_delta< -0.5}) then {_delta=_delta+1;};
    if (_delta<=0) exitWith {_a};
    // Monotone cubic Hermite: continuous cycle speed without overshoot/reversal.
    private _m0=(_left max 0) min (3*_delta);
    private _m1=(_right max 0) min (3*_delta);
    private _sum=(_m0/_delta)^2+(_m1/_delta)^2;
    if (_sum>9) then {private _scale=3/sqrt _sum; _m0=_m0*_scale; _m1=_m1*_scale;};
    private _f2=_f*_f; private _f3=_f2*_f;
    private _p=_a+(3*_f2-2*_f3)*_delta+(_f3-2*_f2+_f)*_m0+(_f3-_f2)*_m1;
    if (_loop) then {_p=_p mod 1;};
    _p max 0 min 1
};
BRP_fnc_posePhase={
    params ["_o","_clip","_slot","_cfgRoot","_start","_a","_b","_f"];
    private _key=_cfgRoot+":"+_clip;
    private _meta=BRP_clipConfig getOrDefault [_key,[]];
    if (count _meta==0) then {
        private _cfg=configFile >> _cfgRoot >> "States" >> _clip;
        private _speed=getNumber (_cfg >> "speed");
        _meta=[getNumber (_cfg >> "looped")>0,if (_speed<0) then {-_speed} else {1/(_speed max 0.001)}];
        BRP_clipConfig set [_key,_meta];
    };
    _meta params ["_loop","_duration"];
    private _pa=_a param [8,[-1,-1,1]]; private _pb=_b param [8,_pa];
    private _id=_o getVariable ["BRP_id",-1];
    private _validA=(_pa select _slot)>=0 && {[_id,_a select 1,_slot,_clip] call BRP_fnc_clipAt==_clip} && {(_a select 1)>=_start};
    private _validB=(_pb select _slot)>=0 && {[_id,_b select 1,_slot,_clip] call BRP_fnc_clipAt==_clip} && {(_b select 1)>=_start};
    if (_validA && {_validB}) exitWith {
        private _gap=(_b select 1)-(_a select 1);
        private _first=_pa select _slot; private _last=_pb select _slot;
        private _delta=_last-_first;
        if (_loop && {_delta< -0.5}) then {_delta=_delta+1;};
        // Keep already-good hand gestures unchanged; smooth body-cycle velocity.
        if (_slot!=0 || {_gap<=0} || {_delta<=0}) exitWith {[_first,_last,_f,_loop] call BRP_fnc_phase};
        private _track=BRP_tracks getOrDefault [_id,[[],0]];
        private _samples=_track select 0; private _index=_track select 1;
        // The surrounding recorded knots are constant between samples. Only the
        // fraction needs to change each display frame.
        private _cached=_track param [2,[]];
        if (count _cached==4 && {(_cached select 0)==_index} && {(_cached select 1)==_clip}) exitWith {
            [_first,_last,_f,_loop,_cached select 2,_cached select 3] call BRP_fnc_phaseCurve
        };
        private _tangents=[_delta,_delta];
        {
            _x params ["_neighbor","_endpoint","_value","_sign","_tangent"];
            if (_neighbor>=0 && {_neighbor<count _samples}) then {
                private _r=_samples select _neighbor;
                private _p=(_r param [8,[-1,-1,1]]) select _slot;
                private _dt=abs ((_r select 1)-(_endpoint select 1));
                if (_p>=0 && {_dt>0} && {_dt<=2000} && {[_id,_r select 1,_slot,_clip] call BRP_fnc_clipAt==_clip}) then {
                    private _d=(_p-_value)*_sign;
                    if (_loop && {_d< -0.5}) then {_d=_d+1;};
                    // Harmonic mean makes both sides of a shared knot use the same
                    // derivative, including irregular sample intervals and stops.
                    private _s0=_delta/_gap; private _s1=(_d max 0)/_dt;
                    _tangents set [_tangent,if (_s1<=0) then {0} else {2*_s0*_s1/(_s0+_s1)*_gap}];
                };
            };
        } forEach [[_index-1,_a,_first,-1,0],[_index+2,_b,_last,1,1]];
        _track set [2,[_index,_clip,_tangents select 0,_tangents select 1]];
        [_first,_last,_f,_loop,_tangents select 0,_tangents select 1] call BRP_fnc_phaseCurve
    };
    // Never lerp a reload/run phase into a different clip's phase at a state boundary.
    // Anchor to whichever endpoint belongs to this clip, extrapolating at clip speed.
    private _phase=(BRP_time-_start)/1000/_duration;
    private _speed=_pa select 2;
    if (_validA) then {_phase=(_pa select _slot)+(BRP_time-(_a select 1))/1000/_duration*_speed;};
    if (!_validA && {_validB}) then {_phase=(_pb select _slot)+(BRP_time-(_b select 1))/1000/_duration*_speed;};
    if (_loop) then {_phase=(_phase max 0) mod 1;};
    _phase max 0 min 1
};
// Gesture weights are separate from body phase. Preserve the recorded envelope,
// and bridge sparse boundaries without delaying shots, reload events or throws.
// Seat clips the pose pack ships, in the order its DR364Pose<slot> classes were baked.
DR364_seatClips=["passenger_bench_1_aim","passenger_flatground_1_aim","passenger_flatground_2_aim","passenger_flatground_3_aim","passenger_flatground_4_aim","passenger_inside_1_aim","passenger_inside_2_aim","passenger_inside_3_aim","passenger_inside_4_aim","passenger_inside_5_aim","passenger_inside_6_aim","passenger_inside_7_aim","passenger_inside_8_aim"];
DR364_seats=createHashMap;
{
    if (isClass (configFile >> "CfgMovesMaleSdr" >> _x)) then {DR364_seats set [_x,_forEachIndex];};
} forEach DR364_seatClips;

DR364_hasSeats=isClass (configFile >> "CfgPatches" >> "DR364Seats");
DR364_fnc_seatedAim={
    params ["_unit","_a","_b","_fraction","_clip"];
    if (!DR364_hasSeats || {isNull objectParent _unit}) exitWith {false};
    private _slot=DR364_seats getOrDefault [_clip,-1];
    if (_slot<0) exitWith {false};
    private _l=_a param [9,[]]; private _r=_b param [9,[]];
    if (count _l!=3 || {vectorMagnitude _l<0.5}) exitWith {false};
    if (count _r!=3 || {vectorMagnitude _r<0.5}) then {_r=_l};
    private _world=_l vectorAdd ((_r vectorDiff _l) vectorMultiply _fraction);
    if (vectorMagnitude _world<0.05) exitWith {false};
    private _dir=vectorNormalized (_unit vectorWorldToModelVisual _world);
    private _yaw=(_dir select 0) atan2 (_dir select 1);
    private _pitch=asin ((_dir select 2) max -1 min 1);
    private _row=round (((_pitch max -70 min 70)+70)/2);
    private _column=((_yaw max -120 min 120)+120)/8;
    private _phase=_column/30;
    _unit switchGesture [format ["DR364Pose%1P%2",_slot,_row],_phase,1,false];
    true
};


BRP_fnc_gesturePose={
    params ["_o","_a","_b","_f","_moves","_driver","_lower","_speed"];
    private _gesture=_o getVariable ["BRP_gesture",""];
    private _last=_o getVariable ["BRP_gesturePose",[]];
    private _blocked=_driver || {_o getVariable ["BRP_dead",false]} || {_lower find "unconscious">=0} || {_lower find "incapacitated">=0};
    if (_blocked) exitWith {
        _o switchGesture ["",0,1,_driver];
        _o setVariable ["BRP_gesturePose",[]];
    };
    private _empty=_gesture in ["","<none>"] || {toLower _gesture find "_player">=0};
    if (_empty && {[_o,_a,_b,_f,_lower] call DR364_fnc_seatedAim}) exitWith {};
    if (_empty) exitWith {
        // Tail only gestures whose recorded removal can cut off masked hand/torso
        // motion. Replay time makes pausing and speed changes deterministic.
        private _tail=false;
        if (count _last==6) then {
            _last params ["_name","_phase","_weight","_time","_duration","_rate"];
            private _nameLower=toLower _name;
            private _end=_o getVariable ["BRP_gestureStart",BRP_time];
            private _u=((BRP_time-_end)/160) max 0 min 1;
            if ((_nameLower find "reload">=0 || {_nameLower find "throw">=0}) && {_u<1} && {BRP_time>=_time} && {BRP_time-_time<400}) then {
                private _p=(_phase+(BRP_time-_time)/1000/(_duration max 0.001)*_rate) min 1;
                private _w=_weight*(1-_u*_u*(3-2*_u));
                _o switchGesture [_name,_p,_w,false];
                _tail=true;
            };
        };
        if (!_tail) then {if (isNil "_BR96ownsGesture" || {!_BR96ownsGesture}) then {_o switchGesture ["",0,1,false];}; _o setVariable ["BRP_gesturePose",[]];};
    };
    private _root=if (isClass (configFile >> "CfgGesturesMale" >> "States" >> _gesture)) then {"CfgGesturesMale"} else {_moves};
    if (!isClass (configFile >> _root >> "States" >> _gesture)) exitWith {_o setVariable ["BRP_gesturePose",[]]; _o switchGesture ["",0,1,false];};
    private _gstart=_o getVariable ["BRP_gestureStart",BRP_time];
    private _gphase=[_o,_gesture,1,_root,_gstart,_a,_b,_f] call BRP_fnc_posePhase;
    private _id=_o getVariable ["BRP_id",-1];
    private _validA=([_id,_a select 1,1,_gesture] call BRP_fnc_clipAt)==_gesture;
    private _validB=([_id,_b select 1,1,_gesture] call BRP_fnc_clipAt)==_gesture;
    private _wa=(_a param [10,[1,1]]) param [1,1];
    private _wb=(_b param [10,[1,1]]) param [1,1];
    private _weight=1;
    if (_validA) then {_weight=_wa;};
    if (_validB) then {_weight=if (_validA) then {_wa+(_wb-_wa)*_f} else {_wb};};
    private _meta=BRP_clipConfig getOrDefault [_root+":"+_gesture,[false,1]];
    // Phase-derived age avoids restarting the entry envelope when seeking into
    // an already-running gesture (checkpoint start timestamps may be synthetic).
    private _age=((BRP_time-_gstart) max (_gphase*(_meta select 1)*1000/(_speed max 0.05))) max 0;
    private _u=(_age/120) min 1;
    _weight=(_weight max 0 min 1) min (_u*_u*(3-2*_u));
    _o switchGesture [_gesture,_gphase,_weight,false];
    _o setVariable ["BRP_gesturePose",[_gesture,_gphase,_weight,BRP_time,_meta select 1,_speed]];
};
BRP_fnc_animate={
    params ["_o","_a","_b","_f"];
    private _anim=_o getVariable ["BRP_animation",""];
    if (_anim=="") exitWith {};
    private _start=_o getVariable ["BRP_animationStart",BRP_time];
    private _moves=_o getVariable ["BRP_moves","CfgMovesMaleSdr"];
    private _phase=[_o,_anim,0,_moves,_start,_a,_b,_f] call BRP_fnc_posePhase;
    private _mounted=!isNull objectParent _o;
    private _driver=_mounted && {_o getVariable ["BRP_driverAimDisabled",false]};
    // A permanently stopped animation clock also prevents procedural head/aim
    // movement from responding to lookAt. Re-anchor body/gesture phases each frame,
    // but let the native aim/head controller advance between frames on foot.
    private _running=BRP_playing && {!BRP_loading};
    private _speedA=(_a param [8,[-1,-1,1]]) select 2;
    private _speedB=(_b param [8,[-1,-1,_speedA]]) select 2;
    private _speed=_speedA+(_speedB-_speedA)*_f;
    _o setAnimSpeedCoef (if (_running && {!_mounted}) then {_speed*BRP_rate} else {0});
    private _lower=toLower _anim;
    private _native=[_o,_anim,_mounted] call BRP_fnc_transitionBody;
    if (_native && {_running}) then {
        // Follow the interpolated reference through SPEED, not switchMove: this
        // keeps the native blend graph intact while correcting its phase every frame.
        private _wanted=_speed;
        if (toLower animationState _o==toLower _anim) then {
            private _error=_phase-(_o getUnitMovesInfo 0);
            private _meta=BRP_clipConfig getOrDefault [_moves+":"+_anim,[false,1]];
            if (_meta select 0) then {
                if (_error>0.5) then {_error=_error-1;};
                if (_error< -0.5) then {_error=_error+1;};
            };
            _wanted=_speed*((1+2*_error) max 0.8 min 1.2);
        };
        private _clock=_o getVariable ["BRP_nativeClock",[BRP_time,_speed]];
        private _dt=((BRP_time-(_clock select 0))/1000) max 0 min 0.1;
        private _coefficient=(_clock select 1)+(_wanted-(_clock select 1))*(1-exp (-_dt/0.08));
        _o setAnimSpeedCoef (_coefficient*BRP_rate);
        _o setVariable ["BRP_nativeClock",[BRP_time,_coefficient]];
    } else {_o setVariable ["BRP_nativeClock",[BRP_time,_speed]];};
    if (!_native) then {
        private _handoff=_o getVariable ["BRP_phaseHandoff",[]];
        if (count _handoff==2) then {
            // Capture offset once, then decay it instead of freezing the old phase.
            private _offset=(_handoff select 0)-_phase;
            private _loop=getNumber (configFile >> _moves >> "States" >> _anim >> "looped")>0;
            if (_loop && {_offset>0.5}) then {_offset=_offset-1;};
            if (_loop && {_offset< -0.5}) then {_offset=_offset+1;};
            _handoff pushBack _offset;
            // The previous fixed 240 ms correction could reverse a walking cycle.
            // Bound correction speed to half the nominal cycle rate (smoothstep's
            // maximum derivative is 1.5), while keeping the first pose continuous.
            private _meta=BRP_clipConfig getOrDefault [_moves+":"+_anim,[false,1]];
            _handoff pushBack (240 max (3000*abs _offset*(_meta select 1)/(_speed max 0.05)));
            _o setVariable ["BRP_phaseHandoff",_handoff];
        };
        if (count _handoff==4) then {
            private _u=((BRP_time-(_handoff select 1))/(_handoff select 3)) max 0 min 1;
            _phase=_phase+(_handoff select 2)*(1-_u*_u*(3-2*_u));
            if (getNumber (configFile >> _moves >> "States" >> _anim >> "looped")>0) then {_phase=(_phase+1) mod 1;} else {_phase=_phase max 0 min 1;};
            if (_u>=1) then {_o setVariable ["BRP_phaseHandoff",[]];};
        };
        // Stable/action/vehicle poses retain the display-frame phase evaluation.
        _o switchMove [_anim,_phase,1,_driver];
    };
    _o setVariable ["BRP_appliedAnimation",_anim];
    _o setVariable ["BRP_lastBodyPhase",_phase];
    if (missionNamespace getVariable ["BRP_profilePoses",false]) then {[_o,_native,_anim,_phase] call BRP_fnc_profilePose;};
    [_o,_a,_b,_f,_moves,_driver,_lower,_speed] call BRP_fnc_gesturePose;
    [_o,_driver] call BRP_fnc_magazinePose;
};
