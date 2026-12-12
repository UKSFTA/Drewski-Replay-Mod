// Local sound emitter. Let Arma execute the soldier animation sound edges so boots,
// materials, and layered SoundSets come from the viewer's loaded game config.
DRC_boots=objNull;
DRC_bootGroup=grpNull;
DRC_bootClip="";
DRC_contactPhase=0;
DRC_gaits=["AmovPercMwlkSrasWrflDf","AmovPercMrunSrasWrflDf","AmovPercMevaSrasWrflDf","AmovPknlMrunSrasWrflDf"] apply {
    private _state=configFile >> "CfgMovesMaleSdr" >> "States" >> _x;
    private _speed=getNumber (_state >> "speed");
    private _edges=(count getArray (_state >> "soundEdge")) max 1;
    private _hz=if (_speed<0) then {-1/_speed} else {_speed};
    [_x,_edges,_hz*_edges]
};
DRC_fnc_releaseBoots={
    if (!isNull DRC_boots) then {deleteVehicle DRC_boots};
    if (!isNull DRC_bootGroup) then {deleteGroup DRC_bootGroup};
    DRC_boots=objNull; DRC_bootGroup=grpNull; DRC_bootClip=""; DRC_contactPhase=0;
};
DRC_fnc_footfalls={
    params ["_distance","_pace","_dt"];
    if (_pace<0.12 || {_distance<=0}) exitWith {
        if (DRC_bootClip!="") then {DRC_boots enableSimulation false;DRC_bootClip=""};
    };
    if (isNull DRC_boots) then {
        // createVehicle* builds scenery. A man needs createUnit, with a group of
        // his own because createUnit takes one; the group goes when he does.
        private _spawn=ASLToATL DRC_feet;
        private _route="createVehicleLocal";
        DRC_boots="B_Soldier_F" createVehicleLocal _spawn;
        if (isNull DRC_boots) then {
            _route="createUnit";
            DRC_bootGroup=createGroup west;
            DRC_boots=DRC_bootGroup createUnit ["B_Soldier_F",_spawn,[],0,"NONE"];
        };
        if (isNull DRC_boots) exitWith {diag_log "DRCCAM|boots|route=none|result=null"};
        DRC_boots hideObject true;
        DRC_boots allowDamage false;
        DRC_boots disableAI "ALL";
        DRC_boots enableAI "ANIM";
        diag_log format ["DRCCAM|boots|route=%1|class=%2|result=%3|pos=%4",_route,typeOf DRC_boots,DRC_boots,getPosATL DRC_boots];
    };
    private _rates=DRC_gaits apply {_x select 2};
    private _rate=if (_pace<1.65) then {(_rates select 0)*_pace/1.65} else {
        if (_pace<3.8) then {linearConversion [1.65,3.8,_pace,_rates select 0,_rates select 1,true]} else {linearConversion [3.8,6.3,_pace,_rates select 1,_rates select 2,true]}
    };
    private _gait=if (DRC_height<1.17) then {3} else {if (_pace<2.15) then {0} else {if (_pace<4.95) then {1} else {2}}};
    (DRC_gaits select _gait) params ["_clip","_edges","_nativeRate"];
    _rate=_rate min (_rates select 2);
    DRC_boots setPosASL DRC_feet;
    if (DRC_bootClip!=_clip) then {
        DRC_boots enableSimulation true;
        DRC_boots switchMove [_clip,(DRC_contactPhase mod _edges)/_edges,1,false];
        DRC_bootClip=_clip;
    };
    DRC_contactPhase=DRC_contactPhase+_rate*_dt;
    DRC_boots setAnimSpeedCoef (_rate/(_nativeRate max 0.001));
};

// Mount offsets and view angles live in the animated host's coordinate system.
DRC_mode="free"; DRC_subject=-1; DRC_slot=0; DRC_label="";
DRC_trim=[0,0,0]; DRC_pan=0; DRC_tilt=0; DRC_host=objNull;
DRC_height=1.55; DRC_gunSpeed=0.35; DRC_trimVelocity=[0,0,0];
DRC_panTarget=0; DRC_tiltTarget=0;
DRC_walkSpeed=1.65; DRC_motion=1; DRC_step=0; DRC_walkVelocity=[0,0,0];
// [display name, right/forward/up offset, local yaw, pitch, FOV]
DRC_gunShots=[
    ["Right rail",[0.13,0.17,0.055],-3,0,0.94],
    ["Left rail",[-0.13,0.17,0.055],3,0,0.94],
    ["Reverse barrel",[0.14,0.71,0.07],-161,5,1.05],
    ["Reload profile",[0.73,0.28,0.08],-103,-7,0.86]
];
DRC_carShots=[
    ["Left rear quarter",[-1.15,-0.82,0.32],13,2,1.05],
    ["Right rear quarter",[1.15,-0.82,0.32],-13,2,1.05],
    ["Front reverse",[1.13,0.92,0.40],-161,2,1.02],
    ["Bonnet",[0.50,0.60,0.64],-5,-3,0.98]
];
DRC_fnc_subject={
    private _ids=[BRP_navSelected,BRP_selected,BRP_follow];
    private _i=_ids findIf {!isNull (BRP_actors getOrDefault [_x,objNull])};
    if (_i<0) then {-1} else {_ids select _i}
};
DRC_fnc_host={
    params ["_mode","_o"];
    if (isNull _o) exitWith {objNull};
    if (_mode=="vehicle") exitWith {if (_o isKindOf "CAManBase") then {objectParent _o} else {_o}};
    if (!(_o isKindOf "CAManBase") || {!isNull objectParent _o}) exitWith {objNull};
    _o
};
DRC_fnc_basis={
    params ["_mode","_o"];
    if (isNull _o) exitWith {[]};
    if (_mode=="vehicle") exitWith {
        private _dir=vectorNormalized vectorDirVisual _o;
        private _right=vectorNormalized (_dir vectorCrossProduct vectorUpVisual _o);
        [_o modelToWorldVisualWorld [0,0,0],_right,_dir,_right vectorCrossProduct _dir]
    };
    private _weapon=currentWeapon _o;
    if (_weapon=="") exitWith {[]};
    private _proxy=switch (_weapon) do {
        case (primaryWeapon _o): {"proxy:\a3\characters_f\proxies\weapon.001"};
        case (handgunWeapon _o): {"proxy:\a3\characters_f\proxies\pistol.001"};
        case (secondaryWeapon _o): {"proxy:\a3\characters_f\proxies\launcher.001"};
        default {""};
    };
    if (_proxy=="") exitWith {[]};
    (_o selectionVectorDirAndUp [_proxy,1]) params ["_y","_z"];
    if (vectorMagnitude (_y vectorCrossProduct _z)<0.5) exitWith {[]};
    private _dir=vectorNormalized (_o vectorModelToWorldVisual ((_y vectorCrossProduct _z) vectorMultiply -1));
    private _right=vectorNormalized (_dir vectorCrossProduct (_o vectorModelToWorldVisual _z));
    [_o modelToWorldVisualWorld (_o selectionPosition [_proxy,1]),_right,_dir,_right vectorCrossProduct _dir]
};
DRC_fnc_transform={
    params ["_v","_right","_dir","_up"];
    (_right vectorMultiply (_v select 0)) vectorAdd (_dir vectorMultiply (_v select 1)) vectorAdd (_up vectorMultiply (_v select 2))
};
DRC_fnc_key={params ["_key"]; [0,1] select (BRP_keys getOrDefault [_key,false])};
DRC_fnc_input={
    if (BRP_cursor) exitWith {[0,0,0]};
    private _v=[([32] call DRC_fnc_key)-([30] call DRC_fnc_key),([17] call DRC_fnc_key)-([31] call DRC_fnc_key),([16] call DRC_fnc_key)-([44] call DRC_fnc_key)];
    _v
};
DRC_fnc_view={
    params ["_pos","_dir","_up","_dt"];
    BRP_camPos=_pos;
    BRP_fov=BRP_fov+(BRP_fovTarget-BRP_fov)*(1-exp (-_dt/0.12));
    BRP_camera camSetFov BRP_fov; BRP_camera camCommit 0;
    BRP_camera setVectorDirAndUp [_dir,_up]; BRP_camera setPosASL _pos;
};
DRC_fnc_mountFrame={
    params ["_dt"];
    if (BRP_loading || {BRP_seekTarget>=0}) exitWith {};
    private _host=[DRC_mode,BRP_actors getOrDefault [DRC_subject,objNull]] call DRC_fnc_host;
    private _basis=[DRC_mode,_host] call DRC_fnc_basis;
    if (_basis isEqualTo []) exitWith {
        if (!DRC_mountWaiting) then {BRP_navMessage="This mount does not work here. Waiting for the player. M releases the camera."};
        DRC_mountWaiting=true;
    };
    if (DRC_mountWaiting) then {BRP_navMessage="Mount restored."};
    DRC_mountWaiting=false;
    _basis params ["_anchor","_r","_f","_u"];
    private _vehicle=DRC_mode=="vehicle";
    private _shot=([DRC_gunShots,DRC_carShots] select _vehicle) select DRC_slot;
    _shot params ["_name","_origin","_yaw","_pitch"];
    if (_vehicle) then {
        if (_host!=DRC_host || {isNil "DRC_box"}) then {DRC_box=boundingBoxReal _host};
        DRC_box params ["_lo","_hi"];
        private _side=_origin select 0; private _long=_origin select 1;
        private _width=((_hi select 0)-(_lo select 0)) max 0.8;
        private _length=((_hi select 1)-(_lo select 1)) max 1;
        private _h=((_hi select 2)-(_lo select 2)) max 0.6;
        _origin=[0.5*((_lo select 0)+(_hi select 0)+_width*_side),0.5*((_lo select 1)+(_hi select 1)+_length*_long),(_lo select 2)+(_h min 3.5)*(_origin select 2)];
    };
    DRC_host=_host;
    private _look=if (_vehicle || {BRP_smoothing<=0}) then {1} else {1-exp (-_dt/BRP_smoothing)};
    DRC_pan=(DRC_pan+(((DRC_panTarget-DRC_pan+540) mod 360)-180)*_look+360) mod 360;
    DRC_tilt=DRC_tilt+(DRC_tiltTarget-DRC_tilt)*_look;
    _yaw=_yaw+DRC_pan; _pitch=(_pitch+DRC_tilt) max -88 min 88;
    private _view=[sin _yaw*cos _pitch,cos _yaw*cos _pitch,sin _pitch];
    private _right=[cos _yaw,-sin _yaw,0]; private _up=_right vectorCrossProduct _view;
    private _input=call DRC_fnc_input;
    if (vectorMagnitude _input>1) then {_input=vectorNormalized _input};
    private _speed=([DRC_gunSpeed,1.5] select _vehicle)*(1+2*([42] call DRC_fnc_key));
    private _desired=([_input,_right,_view,[0,0,1]] call DRC_fnc_transform) vectorMultiply _speed;
    if (_vehicle) then {
        DRC_trim=DRC_trim vectorAdd (_desired vectorMultiply _dt);
    } else {
        // Integrate the operator's offset in weapon coordinates. The anchor tracks the gun every render frame.
        private _delta=DRC_trimVelocity vectorDiff _desired;
        private _blend=1-exp (-_dt/BRP_acceleration);
        DRC_trim=DRC_trim vectorAdd (_desired vectorMultiply _dt) vectorAdd (_delta vectorMultiply (BRP_acceleration*_blend));
        DRC_trimVelocity=DRC_trimVelocity vectorDiff (_delta vectorMultiply _blend);
    };
    private _pos=_anchor vectorAdd ([_origin vectorAdd DRC_trim,_r,_f,_u] call DRC_fnc_transform);
    [_pos,[_view,_r,_f,_u] call DRC_fnc_transform,[_up,_r,_f,_u] call DRC_fnc_transform,_dt] call DRC_fnc_view;
};
DRC_fnc_floor={
    params ["_point","_top","_bottom"];
    private _ground=getTerrainHeightASL _point;
    private _hits=lineIntersectsSurfaces [[_point select 0,_point select 1,_top],[_point select 0,_point select 1,_bottom],BRP_camera,objNull,true,8,"GEOM","NONE"];
    {
        _x params ["_hit","_normal","_obj","_parent"];
        if (isNull _obj) then {_obj=_parent};
        if ((_normal select 2)>0.62 && {isNull _obj || {_obj isKindOf "House"} || {toLower typeOf _obj find "bridge">=0} || {toLower typeOf _obj find "road">=0}}) exitWith {_ground=_ground max (_hit select 2)};
    } forEach _hits;
    _ground
};
DRC_fnc_walkFrame={
    params ["_dt"];
    private _ease=if (BRP_smoothing<=0) then {1} else {1-exp (-_dt/BRP_smoothing)};
    BRP_yaw=BRP_yaw+((((BRP_yawTarget-BRP_yaw+540) mod 360)-180)*_ease);
    BRP_pitch=BRP_pitch+(BRP_pitchTarget-BRP_pitch)*_ease;
    private _r=[cos BRP_yaw,-sin BRP_yaw,0]; private _f=[sin BRP_yaw,cos BRP_yaw,0];
    private _input=call DRC_fnc_input;
    DRC_height=(DRC_height+(_input select 2)*_dt*0.85) max 0.85 min 1.80;
    private _move=(_r vectorMultiply (_input select 0)) vectorAdd (_f vectorMultiply (_input select 1));
    private _speed=(DRC_walkSpeed*(1+2.8*([42] call DRC_fnc_key))) min 6.3;
    private _want=(vectorNormalized _move) vectorMultiply _speed;
    DRC_walkVelocity=DRC_walkVelocity vectorAdd ((_want vectorDiff DRC_walkVelocity) vectorMultiply (1-exp (-_dt/BRP_acceleration)));
    private _travel=DRC_walkVelocity vectorMultiply _dt;
    private _base=DRC_feet; private _next=_base vectorAdd _travel;
    if (vectorMagnitude _travel>0.001) then {
        private _chest=_base vectorAdd [0,0,0.95];
        private _hits=lineIntersectsSurfaces [_chest,(_next vectorAdd [0,0,0.95]) vectorAdd ((vectorNormalized _travel) vectorMultiply 0.19),BRP_camera,objNull,true,1,"GEOM","NONE"];
        if (_hits isNotEqualTo []) then {
            private _n=(_hits select 0) select 1; _n=vectorNormalized [_n select 0,_n select 1,0];
            _travel=_travel vectorDiff (_n vectorMultiply ((_travel vectorDotProduct _n) min 0));
            _next=_base vectorAdd _travel;
        };
        private _z=[_next,(_base select 2)+0.45,(_base select 2)-3] call DRC_fnc_floor;
        if (_z>(_base select 2)+0.44 || {_z<(_base select 2)-0.65}) then {_next=+_base} else {_next set [2,_z]};
    };
    private _distance=_next distance2D _base;
    DRC_feet=_next;
    private _pace=(_distance/(_dt max 0.001)) min 6.3;
    [_distance,_pace,_dt] call DRC_fnc_footfalls;
    private _effort=(_pace/6.3) min 1;
    DRC_step=DRC_step+_distance*(150/(1+_pace*0.20));
    private _a=DRC_motion*(_pace min 1)*(0.018+0.064*_effort);
    private _s=DRC_step;
    private _sway=(_r vectorMultiply (_a*sin _s)) vectorAdd (_f vectorMultiply (_a*0.42*sin (2*_s+30))) vectorAdd [0,0,_a*(0.8-0.16*_effort)*sin (2*_s)];
    private _yaw=BRP_yaw+_a*19*sin _s; private _pitch=BRP_pitch+_a*22*cos (2*_s);
    private _dir=[sin _yaw*cos _pitch,cos _yaw*cos _pitch,sin _pitch];
    private _right=[cos _yaw,-sin _yaw,0]; private _up=_right vectorCrossProduct _dir;
    private _roll=_a*(32*sin _s+9*sin (2.71*_s));
    [_next vectorAdd [0,0,DRC_height] vectorAdd _sway,_dir,(_up vectorMultiply cos _roll) vectorAdd (_right vectorMultiply sin _roll),_dt] call DRC_fnc_view;
};
// First person from a recorded player. The anchor is the subject's eyes and the
// aim authority is the eye direction the recording carries: no live AI look, no
// added bob or sway, because the recorded head motion is the motion.
DRC_fnc_helmetFrame={
    params ["_dt"];
    if (BRP_loading || {BRP_seekTarget>=0}) exitWith {};
    private _o=BRP_actors getOrDefault [DRC_subject,objNull];
    if (isNull _o || {_o getVariable ["BRP_dead",false]}) exitWith {
        if (!DRC_mountWaiting) then {BRP_navMessage="This player is not available. M releases the camera."};
        DRC_mountWaiting=true;
    };
    DRC_mountWaiting=false;
    private _view=_o getVariable ["BRP_eyeDirection",[0,0,0]];
    if (vectorMagnitude _view<0.1) then {_view=eyeDirection _o;};
    if (vectorMagnitude _view<0.1) exitWith {};
    _view=vectorNormalized _view;
    private _look=if (BRP_smoothing<=0) then {1} else {1-exp (-_dt/BRP_smoothing)};
    DRC_pan=(DRC_pan+(((DRC_panTarget-DRC_pan+540) mod 360)-180)*_look+360) mod 360;
    DRC_tilt=DRC_tilt+(DRC_tiltTarget-DRC_tilt)*_look;
    private _yaw=((_view select 0) atan2 (_view select 1))+DRC_pan;
    private _pitch=((asin ((_view select 2) max -1 min 1))+DRC_tilt) max -89 min 89;
    private _dir=[sin _yaw*cos _pitch,cos _yaw*cos _pitch,sin _pitch];
    private _right=[cos _yaw,-sin _yaw,0];
    [_o modelToWorldVisualWorld (_o selectionPosition "eye"),_dir,_right vectorCrossProduct _dir,_dt] call DRC_fnc_view;
};
DRC_fnc_mode={
    params ["_mode"];
    if ((BRP_loading && {!BRP_streaming}) || {BRP_seekTarget>=0}) exitWith {BRP_navMessage="Wait for the seek to finish."; false};
    private _id=call DRC_fnc_subject;
    private _o=BRP_actors getOrDefault [_id,objNull];
    if (_mode=="walk") exitWith {
        private _start=+BRP_camPos; private _z=_start select 2;
        private _relocate=!isNull _o && {DRC_mode!="walk"};
        call BRP_fnc_freeCamera;
        if (_relocate) then {
            private _host=vehicle _o; private _heading=getDirVisual _host;
            _start=(getPosASLVisual _host) vectorAdd [-3.8*sin _heading,-3.8*cos _heading,0]; _z=_start select 2;
            BRP_yaw=_heading; BRP_yawTarget=_heading; BRP_pitch=0; BRP_pitchTarget=0;
        };
        DRC_feet=[_start select 0,_start select 1,[_start,_z+0.6,(getTerrainHeightASL _start)-2] call DRC_fnc_floor];
        DRC_walkVelocity=[0,0,0]; DRC_step=0; DRC_contactPhase=0; DRC_mode="walk"; DRC_label="Shoulder camera";
        diag_log format ["DRCCAM|shoulder|id=%1|feet=%2|height=%3",_id,DRC_feet,DRC_height];
        BRP_navMessage="Shoulder camera. WASD walks. Q rises. Z sinks. Shift runs. Keys 1 to 4 choose the wheel control."; true
    };
    if (_mode=="helmet") exitWith {
        if (isNull _o || {!(_o isKindOf "CAManBase")}) exitWith {
            BRP_navMessage="Select a player to ride the helmet camera.";
            if (BRP_hud && {!BRP_cursor}) then {hintSilent BRP_navMessage}; false
        };
        call BRP_fnc_freeCamera;
        DRC_mode="helmet"; DRC_subject=_id; DRC_slot=0; DRC_host=objNull; DRC_mountWaiting=false;
        DRC_trim=[0,0,0]; DRC_trimVelocity=[0,0,0]; DRC_panTarget=0; DRC_tiltTarget=0; DRC_pan=0; DRC_tilt=0;
        DRC_label="Helmet camera";
        // The recording carries no field of view: it is a player profile setting.
        // 0.75 is this viewer's own default and Arma's normal first person view,
        // so the mode adds no number of its own.
        BRP_fovTarget=0.75;
        diag_log format ["DRCCAM|helmet|id=%1|actor=%2|eye=%3",_id,_o,(_o getVariable ["BRP_eyeDirection",[0,0,0]])];
        BRP_navMessage="Helmet camera at the recorded player's eyes. Mouse looks from the recorded gaze. K shoulder. M free."; true
    };
    private _host=[_mode,_o] call DRC_fnc_host;
    if (([_mode,_host] call DRC_fnc_basis) isEqualTo []) exitWith {
        BRP_navMessage=if (_mode=="vehicle") then {"Select a player in a vehicle, or select a vehicle."} else {"Select a player on foot who holds a weapon the camera can follow."};
        if (BRP_hud && {!BRP_cursor}) then {hintSilent BRP_navMessage}; false
    };
    private _shots=if (_mode=="gun") then {DRC_gunShots} else {DRC_carShots};
    private _slot=if (DRC_mode==_mode && {DRC_subject==_id}) then {(DRC_slot+1) mod count _shots} else {0};
    call BRP_fnc_freeCamera;
    DRC_mode=_mode; DRC_subject=_id; DRC_slot=_slot; DRC_host=objNull; DRC_mountWaiting=false;
    DRC_trim=[0,0,0]; DRC_trimVelocity=[0,0,0]; DRC_panTarget=0; DRC_tiltTarget=0; DRC_pan=0; DRC_tilt=0;
    DRC_label=(_shots select _slot) select 0; BRP_fovTarget=(_shots select _slot) select 4;
    BRP_navMessage=DRC_label; true
};

