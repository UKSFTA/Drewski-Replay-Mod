// Pose packs from an animation addon: the CfgPatches class that carries the clips,
// the prefix of its generated clip names, the marker a pitch family must contain,
// and each clip stem with the extra patch that stem also requires.
BRP_posePacks=[
    ["BR103_Crouch","BR103_","sraswrfl",[["amovpknl",""],["amovperc","BR103_Standing"]]]
];
BR87_enabled=isClass (configFile >> "CfgPatches" >> "DrewskiReplayModPose87");
private _patches = configFile >> "CfgPatches";
private _required = ["BR116Layer","BR117Core"];
_required pushBack "dr365b0";
private _missing = _required select { !(isClass (_patches >> _x)) };
DRM_pitchStatus = "";
if (count _missing == count _required) then {
    DRM_pitchStatus = "  |  Enable Drewski Replay Mod";
} else {
    if (_missing isNotEqualTo []) then { DRM_pitchStatus = "  |  Drewski Replay Mod animation files missing (see RPT)"; };
};
diag_log format ["Drewski Replay Mod animation packages: %1/%2 loaded; missing=%3",count _required - count _missing,count _required,_missing];
BR87_clips=createHashMapFromArray (parseSimpleArray loadFile "replay\pitch-map.sqf");
BR103_crouch=false;
BR103_binPrefixes=createHashMap;
{
    _x params ["_patch","_prefix","_marker","_stems"];
    if (isClass (configFile >> "CfgPatches" >> _patch)) then {BR103_crouch=true;};
    private _miss="";
    {
        _x params ["_stem","_stemPatch"];
        if (_stemPatch=="" || {isClass (configFile >> "CfgPatches" >> _stemPatch)}) then {
            {
                if (((_x find _stem)==0) && {_x find _marker>=0} && {(_x find "_")<0}) then {
                    private _zero=(BR87_clips get _x) select 0;
                    private _generated=_prefix+(_zero select [0,count _zero-1]);
                    // Keep the family the file stored before the probe existed: a missing
                    // class behaves like the old name, a present one is confirmed by config.
                    BR103_binPrefixes set [_zero,_generated];
                    if (!isClass (configFile >> "CfgMovesMaleSdr" >> (_generated+"0")) && {_miss==""}) then {_miss=_generated;};
                };
            } forEach keys BR87_clips;
        };
    } forEach _stems;
    if (_miss!="") then {diag_log format ["DREWSKI_POSEPACK|probe-miss=%1",_miss];};
} forEach BRP_posePacks;

BR96_nativeAnimate=BRP_fnc_animate;
BR96_fnc_request={
    params ["_actor","_a","_b","_fraction"];
    if (!BR87_enabled || {!isNull objectParent _actor} || {_actor getVariable ["BRP_dead",false]}) exitWith {[]};
    private _weapon=currentWeapon _actor;
    if (_weapon=="" || {_weapon!=primaryWeapon _actor} || {count _a<=9 || {count _b<=9}}) exitWith {[]};
    private _gesture=toLower (_actor getVariable ["BRP_gesture",""]);
    if !(_gesture in ["","<none>"] || {_gesture find "_player">=0}) exitWith {[]};
    private _clip=toLower (_actor getVariable ["BRP_animation",""]);
    private _turn=_clip find "_turn";
    if (_turn>=0) then {_clip=_clip select [0,_turn];};
    private _poses=BR87_clips getOrDefault [_clip,[]];
    if (_poses isEqualTo []) exitWith {[]};
    private _left=_a select 9;
    private _direction=_left vectorAdd (((_b select 9) vectorDiff _left) vectorMultiply _fraction);
    if (vectorMagnitude _direction<0.01) exitWith {[]};
    private _pitch=asin (((vectorNormalized _direction) select 2) max -1 min 1);
    [_weapon,_pitch,_poses]
};
BR96_fnc_pitch={
    params ["_actor","_weapon"];
    asin (((vectorNormalized (_actor weaponDirection _weapon)) select 2) max -1 min 1)
};
BRP_fnc_animate={
    params ["_actor","_a","_b","_fraction"];
    private _request=_this call BR96_fnc_request;
    private _last=_actor getVariable ["BR96_controller",[]];
    private _tail=_actor getVariable ["BRP_gesturePose",[]];
    if (count _tail==6 && {BRP_time-(_actor getVariable ["BRP_gestureStart",-1000])<160}) then {
        private _name=toLower (_tail select 0);
        if (_name find "reload">=0 || {_name find "throw">=0}) then {_request=[];};
    };
    // This local is visible to the nested gesture evaluator for this actor only.
    private _BR96ownsGesture=count _request==3;
    if (!_BR96ownsGesture && {count _last>0}) then {
        _actor switchGesture ["",0,1,false];
        _actor setVariable ["BR96_controller",nil];
    };
    _this call BR96_nativeAnimate;
    if (!_BR96ownsGesture) exitWith {};
    _request params ["_weapon","_goal","_poses"];
    private _phase=_actor getVariable ["BRP_lastBodyPhase",0];
    private _handoff=count (_actor getVariable ["BRP_nativeTransition",[]])>0;
    if (_handoff) then {
        private _displayed=toLower animationState _actor;
        private _turn=_displayed find "_turn";
        if (_turn>=0) then {_displayed=_displayed select [0,_turn];};
        private _displayedPoses=BR87_clips getOrDefault [_displayed,[]];
        if (count _displayedPoses==2) then {
            _poses=_displayedPoses;
            _phase=(_actor getUnitMovesInfo 0) max 0 min 1;
        } else {
            // The graph can traverse an unrecorded intermediate state. Keep the last
            // compatible upper-body sample while the existing body graph passes through.
            private _held=_actor getVariable ["BR103_poseSample",[]];
            if (count _held==3 && {_held select 0 == _weapon} && {count _last>0}) then {
                _poses=_held select 1; _phase=_held select 2;
            };
        };
    };
    _actor setVariable ["BR103_poseSample",[_weapon,_poses,_phase]];

    // These crouched locomotion assets carry the correction in the pose itself.
    // A native simulation step can change a fractional gesture weight between render updates.
    if (BR103_crouch && {(_poses select 0) in BR103_binPrefixes}) exitWith {
        private _prefix=BR103_binPrefixes get (_poses select 0);
        private _history=_actor getVariable ["BR103_fullPose",[]];
        private _bias=0;
        if (count _history==5 && {count _last>0} && {_weapon==(_history select 0)} && {BRP_time>=(_history select 4)} && {BRP_time-(_history select 4)<300}) then {
            _history params ["","_oldPrefix","_oldBias","_oldError","_stamp"];
            if (_prefix==_oldPrefix) then {
                private _gain=1-exp (-((BRP_time-_stamp) min 80)/100);
                _bias=(_oldBias+(_oldError max -20 min 20)*_gain) max -55 min 55;
            } else {_bias=_oldBias;};
        };
        private _index=2 * round ((((_goal+_bias) max -90 min 90)+90)/4);
        _actor switchGesture [format ["%1%2",_prefix,_index],_phase,1,false];
        private _measured=[_actor,_weapon] call BR96_fnc_pitch;
        _actor setVariable ["BR96_controller",[_weapon,_goal,_goal+_bias,_measured,BRP_time]];
        _actor setVariable ["BR103_fullPose",[_weapon,_prefix,_bias,_goal-_measured,BRP_time]];
    };

    private _before=[_actor,_weapon] call BR96_fnc_pitch;
    private _drive=_goal-_before;
    if (count _last==5 && {_weapon==(_last select 0)} && {BRP_time>=(_last select 4)} && {BRP_time-(_last select 4)<500}) then {
        _last params ["","_oldGoal","_oldDrive","_achieved","_stamp"];
        // Predict recorded motion immediately. Correct residual model error on a
        // 90 ms clock; never try neutral/full poses on the visible character.
        private _gain=if (_handoff) then {0} else {1-exp (-((BRP_time-_stamp) min 100)/90)};
        _drive=_oldDrive+(_goal-_oldGoal)+((_oldGoal-_achieved) max -20 min 20)*_gain;
    };
    _drive=_drive max -90 min 90;
    _actor switchGesture [_poses select (if (_drive>=0) then {1} else {0}),_phase,sqrt (abs _drive/90),false];
    private _measured=[_actor,_weapon] call BR96_fnc_pitch;
    _actor setVariable ["BR96_controller",[_weapon,_goal,_drive,_measured,BRP_time]];
    _actor setVariable ["BR96_before",_before];
};
