BRP_camera="camera" camCreate (ASLToAGL (BRP_origin vectorAdd [0,-35,20]));
BRP_camera cameraEffect ["INTERNAL","BACK"];
BRP_camera camSetFocus [-1,-1]; BRP_camera camSetFov 0.75; BRP_camera camCommit 0;
BRP_camPos=BRP_origin vectorAdd [0,-35,20]; BRP_velocity=[0,0,0];
BRP_yaw=0; BRP_pitch=-25; BRP_yawTarget=0; BRP_pitchTarget=-25;
BRP_speed=15; BRP_fov=0.75; BRP_fovTarget=0.75; BRP_acceleration=0.4; BRP_smoothing=0.18; BRP_wheelMode=1;
BRP_anchor=[]; BRP_anchorDistance=30; BRP_followLast=[];
BRP_fnc_wheel = {
    params ["_amount"];
    if (DRC_mode=="gun" && {BRP_wheelMode==1}) exitWith {DRC_gunSpeed=(DRC_gunSpeed*exp (_amount*0.12)) max 0.03 min 4};
    if (DRC_mode=="walk" && {BRP_wheelMode==1}) exitWith {DRC_walkSpeed=(DRC_walkSpeed*exp (_amount*0.12)) max 0.30 min 6.3};
    if (DRC_mode in ["vehicle","helmet"]) exitWith {BRP_fovTarget=(BRP_fovTarget*exp (-_amount*0.08)) max 0.125 min 1.4};
    switch BRP_wheelMode do {
        case 1: {BRP_speed=(BRP_speed*exp (_amount*0.12)) max 0.1 min 500;};
        case 2: {BRP_fovTarget=(BRP_fovTarget-_amount*0.025) max 0.125 min 1.4;};
        case 3: {BRP_acceleration=(BRP_acceleration+_amount*0.05) max 0.05 min 3;};
        case 4: {BRP_smoothing=(BRP_smoothing+_amount*0.025) max 0 min 1;};
    };
};
BRP_fnc_anchor = {
    // The orbit centre is the point the camera is looking at: the first thing
    // along the view ray. screenToWorld answers for terrain only, so over water
    // it gave the sea bed and, when the ray missed terrain entirely, the ground
    // under the camera, which put the orbit in the wrong place at sea.
    private _dir=[sin BRP_yaw*cos BRP_pitch,cos BRP_yaw*cos BRP_pitch,sin BRP_pitch];
    private _far=BRP_camPos vectorAdd (_dir vectorMultiply 20000);
    private _anchor=[];
    private _surfaces=lineIntersectsSurfaces [BRP_camPos,_far,BRP_camera,objNull,true,1,"GEOM","NONE"];
    if (_surfaces isNotEqualTo []) then {_anchor=(_surfaces select 0) select 0;};
    if (_anchor isEqualTo []) then {
        private _terrain=terrainIntersectASL [BRP_camPos,_far];
        private _water=[];
        if ((_dir select 2)<-0.001) then {
            private _t=(0-(BRP_camPos select 2))/(_dir select 2);
            if (_t>0) then {_water=BRP_camPos vectorAdd (_dir vectorMultiply _t);};
        };
        if (_water isNotEqualTo [] && {(_terrain isEqualTo []) || {(BRP_camPos distance2D _water)<(BRP_camPos distance2D _terrain)}}) then {_anchor=_water;} else {_anchor=_terrain;};
    };
    if (_anchor isEqualTo []) then {_anchor=BRP_camPos vectorAdd (_dir vectorMultiply 200);};
    BRP_anchor=_anchor; BRP_anchorDistance=(BRP_camPos distance _anchor) max 1;
    private _aim=vectorNormalized (_anchor vectorDiff BRP_camPos);
    BRP_yawTarget=(_aim select 0) atan2 (_aim select 1); BRP_pitchTarget=asin (_aim select 2);
    BRP_follow=-1; BRP_velocity=[0,0,0];
};
BRP_fnc_keyDown = {
    params ["_display","_key"];
    // Date edits own their keys; typing 1/2/3/4 must not alter the camera or timeline.
    if (BRP_cursor && {ctrlType (focusedCtrl _display)==2}) exitWith {false};
    if (BRP_cursor && {_key==57} && {ctrlType (focusedCtrl _display)==1}) exitWith {false};
    if (BRP_cursor && {ctrlType (focusedCtrl _display) in [4,5]} && {_key in [28,57,200,208,203,205,201,209,199,207]}) exitWith {false};
    private _repeat=BRP_keys getOrDefault [_key,false]; BRP_keys set [_key,true];
    if (_key in [34,36,37,46]) exitWith {
        if (!_repeat) then {
            private _ok=[["gun","vehicle","walk","helmet"] select ([34,36,37,46] find _key)] call DRC_fnc_mode;
            diag_log format ["DRCCAM|switch|key=%1|mode=%2|ok=%3|msg=%4",_key,DRC_mode,_ok,BRP_navMessage];
            if (_ok && {BRP_cursor}) then {closeDialog 0; BRP_keys set [_key,true]};
        }; true
    };
    if (!_repeat) then {
        // Following is sticky. A movement key offsets the camera around the
        // subject; only F on the same subject, another subject, or the free
        // camera ends it.
        if (!BRP_cursor && {BRP_follow>=0} && {_key in [17,30,31,32,16,44]}) then {
            diag_log format ["DRCCAM|follow|key=%1|id=%2|pos=%3",_key,BRP_follow,BRP_camPos];
        };
        switch _key do {
            case 67: {BRP_bulletLines=!BRP_bulletLines;hintSilent format ["Bullet highlights %1",["off","on"] select BRP_bulletLines];};
            case 68: {BRP_arcLines=!BRP_arcLines;hintSilent format ["Grenade arcs %1",["off","on"] select BRP_arcLines];};
            case 47: {call BRP_fnc_nvg;};
            case 19: {call BRP_fnc_restoreLight;};
            case 50: {call BRP_fnc_freeCamera;};
            case 35: {BRP_hud=!BRP_hud; if (!BRP_hud && {BRP_cursor}) then {closeDialog 0;}; call BRP_fnc_visibility;};
            case 15: {if (BRP_hud) then {if (BRP_cursor) then {closeDialog 0;} else {call BRP_fnc_openControls;};};};
            case 57: {[!BRP_playing,["Paused","Playing"] select (!BRP_playing)] call BRP_fnc_pause;};
            case 2: {BRP_wheelMode=1;}; case 3: {BRP_wheelMode=2;}; case 4: {BRP_wheelMode=3;}; case 5: {BRP_wheelMode=4;};
            case 33: {
                if (DRC_mode!="free") then {call BRP_fnc_freeCamera};
                BRP_follow=if (BRP_follow==BRP_navSelected) then {-1} else {BRP_navSelected};
                private _subject=BRP_actors getOrDefault [BRP_follow,objNull];
                BRP_followLast=if (isNull _subject || {BRP_loading}) then {[]} else {getPosASLVisual _subject};
            };
            case 203: {[(call BRP_fnc_cursorTime)-15000] call BRP_fnc_seek;};
            case 205: {[(call BRP_fnc_cursorTime)+15000] call BRP_fnc_seek;};
        };
    };
    _key in [67,68,19,47,50,35,15,57,2,3,4,5,33,46,203,205,17,30,31,32,16,44,42]
};
BRP_fnc_keyUp = {params ["_display","_key"]; BRP_keys deleteAt _key; false};
(findDisplay 46) displayAddEventHandler ["KeyDown",{_this call BRP_fnc_keyDown}];
(findDisplay 46) displayAddEventHandler ["KeyUp",{_this call BRP_fnc_keyUp}];
(findDisplay 46) displayAddEventHandler ["MouseMoving",{
    if (!BRP_cursor && {!BRS_on} && {!BRD_on} && {isGameFocused}) then {
        if (DRC_mode in ["gun","vehicle","helmet"]) exitWith {
            DRC_panTarget=(DRC_panTarget+(_this select 1)*0.45) mod 360;
            DRC_tiltTarget=(DRC_tiltTarget-(_this select 2)*0.45*([1,-1] select reversedMouseY)) max -88 min 88;
        };
        BRP_yawTarget=BRP_yawTarget+(_this select 1)*0.5;
        private _dy=(_this select 2)*(if (reversedMouseY) then {-1} else {1});
        BRP_pitchTarget=(BRP_pitchTarget-_dy*0.5) max -89 min 89;
    };
}];
(findDisplay 46) displayAddEventHandler ["MouseZChanged",{if (!BRP_cursor && {!BRS_on} && {!BRD_on}) then {[_this select 1] call BRP_fnc_wheel;};}];
(findDisplay 46) displayAddEventHandler ["MouseButtonDown",{
    if ((_this select 1)==0 && {call DRL_fnc_cleanClick}) exitWith {true};
    if ((_this select 1)==1 && {DRC_mode=="free"}) then {[[0.5,0.5]] call BRP_fnc_anchor;};
    if ((_this select 1)==0 && {BRP_hud}) then {[[0.5,0.5]] call BRP_fnc_pick;};
    true
}];
(findDisplay 46) displayAddEventHandler ["MouseButtonUp",{if ((_this select 1)==1) then {BRP_anchor=[];}; true}];
BRP_fnc_cameraFrame = {
    params ["_dt"];
    if (DRC_mode!="walk" && {!isNull DRC_boots}) then {call DRC_fnc_releaseBoots};
    if (DRC_mode=="walk") exitWith {[_dt] call DRC_fnc_walkFrame};
    if (DRC_mode=="helmet") exitWith {[_dt] call DRC_fnc_helmetFrame};
    if (DRC_mode in ["gun","vehicle"]) exitWith {[_dt] call DRC_fnc_mountFrame};
    private _ease=if (BRP_smoothing<=0) then {1} else {1-exp (-_dt/BRP_smoothing)};
    private _yawDelta=((BRP_yawTarget-BRP_yaw+540) mod 360)-180;
    BRP_yaw=(BRP_yaw+_yawDelta*_ease+360) mod 360;
    BRP_yawTarget=(BRP_yawTarget+360) mod 360;
    BRP_pitch=BRP_pitch+(BRP_pitchTarget-BRP_pitch)*_ease;
    BRP_fov=BRP_fov+(BRP_fovTarget-BRP_fov)*(1-exp (-_dt/0.15));
    private _dir=[sin BRP_yaw*cos BRP_pitch,cos BRP_yaw*cos BRP_pitch,sin BRP_pitch];
    private _right=[cos BRP_yaw,-sin BRP_yaw,0];
    private _up=_right vectorCrossProduct _dir;
    private _input=[0,0,0];
    if (!BRP_cursor) then {
        if (BRP_keys getOrDefault [17,false]) then {_input=_input vectorAdd _dir;};
        if (BRP_keys getOrDefault [31,false]) then {_input=_input vectorDiff _dir;};
        if (BRP_keys getOrDefault [32,false]) then {_input=_input vectorAdd _right;};
        if (BRP_keys getOrDefault [30,false]) then {_input=_input vectorDiff _right;};
        if (BRP_keys getOrDefault [16,false]) then {_input=_input vectorAdd [0,0,1];};
        if (BRP_keys getOrDefault [44,false]) then {_input=_input vectorDiff [0,0,1];};
    };
    private _speed=BRP_speed*([1, 3] select (BRP_keys getOrDefault [42,false]));
    if (vectorMagnitude _input>1) then {_input=vectorNormalized _input;};
    private _desired=_input vectorMultiply _speed;
    BRP_velocity=BRP_velocity vectorAdd ((_desired vectorDiff BRP_velocity) vectorMultiply (1-exp (-_dt/BRP_acceleration)));
    if (count BRP_anchor>0) then {
        BRP_anchorDistance=(BRP_anchorDistance-(BRP_velocity vectorDotProduct _dir)*_dt) max 1;
        BRP_camPos=BRP_anchor vectorDiff (_dir vectorMultiply BRP_anchorDistance);
    } else {BRP_camPos=BRP_camPos vectorAdd (BRP_velocity vectorMultiply _dt);};
    // A seek replaces actors over several frames. Keep the last committed position
    // until the new actor is placed so its displacement carries our camera offset.
    if (BRP_follow>=0 && {!BRP_loading} && {BRP_seekTarget<0}) then {
        private _o=BRP_actors getOrDefault [BRP_follow,objNull];
        if (!isNull _o) then {private _pos=getPosASLVisual _o; if (BRP_followLast isNotEqualTo []) then {BRP_camPos=BRP_camPos vectorAdd (_pos vectorDiff BRP_followLast);}; BRP_followLast=_pos;};
    };
    BRP_camPos set [2,(BRP_camPos select 2) max ((getTerrainHeightASL BRP_camPos)+0.5)];
    BRP_camera camSetFov BRP_fov; BRP_camera camCommit 0;
    BRP_camera setVectorDirAndUp [_dir,_up]; BRP_camera setPosASL BRP_camPos;
};
