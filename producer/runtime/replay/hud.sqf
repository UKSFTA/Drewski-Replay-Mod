BRP_fnc_clock = {
    params ["_ms"];
    private _s=floor (_ms/1000); private _m=floor (_s/60); private _h=floor (_m/60);
    private _pad={params ["_n"]; if (_n<10) then {"0"+str _n} else {str _n}};
    format ["%1:%2:%3",[_h] call _pad,[_m mod 60] call _pad,[_s mod 60] call _pad]
};
BRP_fnc_visibility = {
    showHUD [BRP_hud,false,false,false,false,false,false,false,false,false,BRP_hud];
    cameraEffectEnableHUD BRP_hud;
    private _overlay=uiNamespace getVariable ["BRP_overlay",displayNull];
    if (!isNull _overlay) then {{if (ctrlIDC _x!=121) then {_x ctrlShow (BRP_hud && {!BRP_cursor});};} forEach allControls _overlay;};
    call BRP_fnc_pausedState;
};
BRP_fnc_zoomTimeline = {
    params ["_factor"];
    private _width=(((BRP_window select 1)-(BRP_window select 0))*_factor) max 1000 min (BRP_duration max 1000);
    private _left=((call BRP_fnc_cursorTime)-_width/2) max 0 min ((BRP_duration-_width) max 0);
    BRP_window=[_left,(_left+_width) min (BRP_duration max 1)];
};
BRP_fnc_pausedState = {
    private _overlay=uiNamespace getVariable ["BRP_overlay",displayNull];
    if (isNull _overlay) exitWith {};
    private _badge=_overlay displayCtrl 121;
    if (isNull _badge) exitWith {};
    _badge ctrlShow (!BRP_playing && {!BRP_cursor});
};
BRP_fnc_buildHud = {
    params ["_display","_interactive"];
    private _x=safeZoneX+0.035*safeZoneW; private _y=safeZoneY+0.80*safeZoneH; private _w=0.93*safeZoneW;
    private _bg=_display ctrlCreate ["RscText",100]; _bg ctrlSetPosition [_x,_y,_w,0.16*safeZoneH]; _bg ctrlSetBackgroundColor [0.015,0.025,0.032,0.9]; _bg ctrlCommit 0;
    private _title=_display ctrlCreate ["RscText",101]; _title ctrlSetPosition [_x+0.01,_y+0.005,_w-0.02,0.035*safeZoneH]; _title ctrlSetTextColor [0.7,0.88,0.89,1]; _title ctrlCommit 0;
    private _bar=_display ctrlCreate [if (_interactive) then {"RscXSliderH"} else {"RscProgress"},102];
    _bar ctrlSetPosition [_x+0.01,_y+0.043*safeZoneH,_w-0.02,0.022*safeZoneH]; _bar ctrlCommit 0;
    if (_interactive) then {
        _bar ctrlAddEventHandler ["SliderPosChanged",{if (!(missionNamespace getVariable ["BRP_syncSlider",false])) then {[_this select 1] call BRP_fnc_seek;};}];
        _bar ctrlAddEventHandler ["MouseZChanged",{[if ((_this select 1)>0) then {0.5} else {2}] call BRP_fnc_zoomTimeline; true}];
    };
    private _range=_display ctrlCreate ["RscText",105]; _range ctrlSetPosition [_x+0.01,_y+0.065*safeZoneH,_w-0.02,0.02*safeZoneH]; _range ctrlSetTextColor [0.5,0.65,0.68,1]; _range ctrlSetFontHeight (0.016*safeZoneH); _range ctrlCommit 0;
    _bar ctrlSetTooltip "Drag to move through the replay. The mouse wheel zooms the timeline around the playhead.";
    private _help=_display ctrlCreate ["RscText",103]; _help ctrlSetPosition [_x+0.01,_y+0.085*safeZoneH,_w-0.02,0.021*safeZoneH]; _help ctrlSetTextColor [0.65,0.72,0.76,1]; _help ctrlSetText "Tab opens the replay menus and the controls guide."; _help ctrlCommit 0;
    private _paused=_display ctrlCreate ["RscStructuredText",121]; _paused ctrlSetPosition [safeZoneX+0.36*safeZoneW,safeZoneY+0.42*safeZoneH,0.28*safeZoneW,0.09*safeZoneH]; _paused ctrlSetBackgroundColor [0.015,0.025,0.032,0.75]; _paused ctrlSetStructuredText parseText "<t align='center' shadow='2' size='2.6' color='#FFFFFF'>PAUSED</t>"; _paused ctrlCommit 0;
    if (_interactive) then {
        {
            _x params ["_label","_action"];
            private _rateMenu=_forEachIndex==1;
            private _button=_display ctrlCreate [if (_rateMenu) then {"RscCombo"} else {"RscButton"},110+_forEachIndex];
            _button ctrlSetText _label; _button ctrlSetPosition [safeZoneX+0.045*safeZoneW+_forEachIndex*0.13*safeZoneW,safeZoneY+0.913*safeZoneH,0.12*safeZoneW,0.032*safeZoneH];
            if (_rateMenu) then {
                {_button lbAdd _x;} forEach ["Speed 10%","Speed 25%","Speed 50%","Speed 1x","Speed 2x","Speed 4x"];
                _button lbSetCurSel (BRP_rates find BRP_rate);
                _button ctrlAddEventHandler ["LBSelChanged",{private _i=_this select 1; if (_i>=0 && {_i<count BRP_rates}) then {BRP_rate=BRP_rates select _i;};}];
            } else {_button ctrlAddEventHandler ["ButtonClick",_action];}; _button ctrlCommit 0;
        } forEach [
            ["Play / pause",{[!BRP_playing] call BRP_fnc_pause;}],
            ["Playback rate",{}],
            ["+",{[0.5] call BRP_fnc_zoomTimeline;}],
            ["-",{[2] call BRP_fnc_zoomTimeline;}],
            ["Fit",{BRP_window=[0,BRP_duration max 1];}],
            ["Close",{closeDialog 0;}],
            ["Hide [H]",{BRP_hud=false; closeDialog 0; call BRP_fnc_visibility;}]
        ];
    } else {
        private _hint=_display ctrlCreate ["RscText",104]; _hint ctrlSetPosition [_x+0.01,_y+0.112*safeZoneH,_w-0.02,0.03*safeZoneH];
        _hint ctrlSetText "Tab controls   |   Space play or pause   |   Arrows seek 15 s   |   M free camera   |   V night vision   |   H clean view"; _hint ctrlSetTextColor [0.9,0.76,0.5,1]; _hint ctrlCommit 0;
    };
    if (_interactive) then {
        private _smoothing=_display ctrlCreate ["RscCombo",117];
        {_smoothing lbAdd _x;} forEach ["Vehicles: Exact","Vehicles: Light · 0.2 s","Vehicles: Medium · 0.5 s","Vehicles: Heavy · 1 s"];
        _smoothing lbSetCurSel BRP_vehicleFilterMode;
        _smoothing ctrlAddEventHandler ["LBSelChanged",{BRP_vehicleFilterMode=(_this select 1) max 0 min 3;}];
        _smoothing ctrlSetTooltip "Vehicle motion only. Higher smoothing adds lag and rounds turns. Shots and events keep their original times. Exact is the most faithful.";
    };
    [_display,_interactive] call BRP_fnc_compactTimeline;
};
BRP_fnc_openControls = {
    if (!BRP_hud || {BRP_cursor}) exitWith {};
    createDialog "BRP_Controls"; BRP_cursor=true; BRP_keys=createHashMap; BRP_anchor=[];
    private _display=uiNamespace getVariable ["BRP_controls",displayNull];
    [_display,true] call BRP_fnc_buildHud;
    [_display] call BRP_fnc_navigationUI;
    // Lighting is a closed-by-default popover.
    _display displayAddEventHandler ["KeyDown",{_this call BRP_fnc_keyDown}];
    _display displayAddEventHandler ["KeyUp",{_this call BRP_fnc_keyUp}];
    _display displayAddEventHandler ["MouseButtonDown",{
        if ((_this select 1)==0 && {!([_this select 0,_this select 2,_this select 3] call BRP_fnc_uiHit)}) then {[[(_this select 2),(_this select 3)]] call BRP_fnc_pick;};
        false
    }];
    call BRP_fnc_visibility;
};
BRP_fnc_hudFrame = {
    if (!BRP_hud) exitWith {};
    private _d=if (BRP_cursor) then {uiNamespace getVariable ["BRP_controls",displayNull]} else {uiNamespace getVariable ["BRP_overlay",displayNull]};
    if (isNull _d) exitWith {};
    if (diag_tickTime<(_d getVariable ["BRP_hudNext",0])) exitWith {};
    _d setVariable ["BRP_hudNext",diag_tickTime+0.05];
    if (BRP_cursor) then {
        switch (_d getVariable ["BRP_panel",""]) do {
            case "lighting": {[_d] call BRP_fnc_lightUIFrame;};
            case "subjects": {[_d] call DRL_fnc_panelFrame;};
        };
        [_d] call BRP_fnc_navigationFrame;
    };
    private _cursor=call BRP_fnc_cursorTime;
    if (_cursor<(BRP_window select 0) || {_cursor>(BRP_window select 1)}) then {[1] call BRP_fnc_zoomTimeline;};
    private _mode=["Speed","FOV","Acceleration","Look smoothing"] select (BRP_wheelMode-1);
    private _setting=[BRP_speed,BRP_fov,BRP_acceleration,BRP_smoothing] select (BRP_wheelMode-1);
    private _cameraLabel=if (BRD_on) then {"DIRECTOR  |  "+(if (count BRD_shot>0) then {BRD_shot get "name"} else {"Scouting..."})} else {format ["%1  |  %2 %3",if (BRP_follow>=0) then {"FOLLOW"} else {"FREE CAMERA"},_mode,_setting toFixed 2]};
    if (BRS_on) then {_cameraLabel="STUDIO  |  "+BRS_shotName;};
    if (DRC_mode=="vehicle") then {_cameraLabel=DRC_label};
    if (DRC_mode in ["walk","gun"]) then {private _value=[([DRC_gunSpeed,DRC_walkSpeed] select (DRC_mode=="walk")),BRP_fovTarget,BRP_acceleration,BRP_smoothing] select (BRP_wheelMode-1);_cameraLabel=format ["%1  |  Wheel %2: %3 %4",DRC_label,BRP_wheelMode,_mode,_value toFixed 2];if (DRC_mode=="walk") then {_cameraLabel=_cameraLabel+format ["  |  %1 m",DRC_height toFixed 2]}};
    if (DRC_mode=="helmet") then {_cameraLabel=format ["%1  |  FOV %2",DRC_label,BRP_fovTarget toFixed 2]};
    (_d displayCtrl 101) ctrlSetText format ["Drewski Replay Mod   %1 / %2   |   %3  %4x   |   %5",[_cursor] call BRP_fnc_clock,[BRP_duration] call BRP_fnc_clock,if (BRP_seekTarget>=0) then {if (diag_tickTime<BRP_seekDeadline) then {"PREVIEW"} else {"SEEKING"}} else {if (BRP_loading) then {"LOADING"} else {if (BRP_playing) then {"PLAY"} else {"PAUSED"}}},BRP_rate,_cameraLabel + (missionNamespace getVariable ["DRM_pitchStatus",""])];
    (_d displayCtrl 103) ctrlSetText ("F9 bullet lines | F10 grenade arcs | " + (if (BRD_on || BRS_on) then {"N next shot   |   B hold or release   |   M free camera   |   H clean image   |   Tab controls"} else {switch DRC_mode do {case "walk":{"WASD walk   |   Shift run   |   Q up   Z down   |   C helmet   |   M free"}; case "helmet":{"C helmet   |   K shoulder   |   G gun   |   J vehicle   |   M free"}; case "free":{"WASD move   |   Q Z up down   |   G gun   J vehicle   K shoulder   C helmet   |   RMB orbit"}; case "gun":{"WASD Q Z offset   |   Wheel: 1 speed  2 FOV  3 movement  4 look   |   G next   |   K shoulder   C helmet   |   M free"}; default {"WASD Q Z offset   |   Mouse aim   |   Wheel lens   |   J next   |   G gun   K shoulder   C helmet   |   M free"}}}));
    (_d displayCtrl 105) ctrlSetText format ["VISIBLE RANGE   %1  -  %2",[BRP_window select 0] call BRP_fnc_clock,[BRP_window select 1] call BRP_fnc_clock];
    if (BRP_cursor) then {
        (_d displayCtrl 110) ctrlSetText (if (BRP_playing) then {"Pause (Space)"} else {"Play (Space)"});
        
    };
    private _bar=_d displayCtrl 102;
    if (BRP_cursor) then {BRP_syncSlider=true; _bar sliderSetRange BRP_window; _bar sliderSetPosition _cursor; BRP_syncSlider=false;} else {
        _bar progressSetPosition ((_cursor-(BRP_window select 0))/(((BRP_window select 1)-(BRP_window select 0)) max 1));
    };
};
BRP_fnc_pick = {
    params ["_mouse"];
    private _best=0.045; private _selected=-1;
    {
        _x params ["_id","_p"];
        private _d=_mouse distance2D _p;
        if (_d<_best) then {_best=_d;_selected=_id;};
    } forEach (missionNamespace getVariable ["BR102_pickRows",[]]);
    if (_selected<0) exitWith {};
    BRP_selected=_selected;
    BRP_navSelected=_selected;
};
BRP_fnc_labels = {
    private _near=missionNamespace getVariable ["BR90_labels",[]];
    private _radius=3000 min BR102_range;
    private _origin=getPosASL BRP_camera;
    if (diag_tickTime >= (missionNamespace getVariable ["BR90_labelsDue",-1]) || {BRP_chunk!=(missionNamespace getVariable ["BR90_labelChunk",-1])} || {_radius!=(missionNamespace getVariable ["BR102_labelRadius",-1])} || {(_origin distanceSqr (missionNamespace getVariable ["BR90_labelOrigin",[0,0,0]]))>2500}) then {
        _near=[];
        {
            _x params ["_kind","_id","_o"];
            if (isNull _o) then {continue};
            private _visual=_o getVariable ["BRV43_visual",objNull];
            if (isObjectHidden _o && {isNull _visual}) then {continue};
            private _parent=objectParent _o;
            if (_kind==0 && {((crew _o) findIf {(_x getVariable ["BRP_id",-1])>=0})>=0}) then {continue};
            private _anchor=if (!isNull _visual) then {_visual} else {if (isNull _parent) then {_o} else {_parent}};
            private _d2=(getPosASLVisual _anchor) distanceSqr _origin;
            if (_d2>_radius*_radius) then {continue};
            private _context=BRP_context getOrDefault [_id,[]];
            if (count _context!=6) then {continue};
            private _def=_context select 1;
            if (!isNull _parent && {!(_def param [7,false])}) then {continue};
            _near pushBack [_d2,_id,_o,_anchor,0];
        } forEach BR102_near;
        _near sort true;
        _near resize ((count _near) min 200);
        private _groups=createHashMap;
        {
            _x params ["","_id","_o","_anchor"];
            if (_anchor!=_o && {_anchor!=(_o getVariable ["BRV43_visual",objNull])}) then {
                private _key=_anchor getVariable ["BRP_id",-1];
                private _rows=_groups getOrDefault [_key,[]];
                _rows pushBack [_id,_forEachIndex];_groups set [_key,_rows];
            };
        } forEach _near;
        {
            _y sort true;
            {(_near select (_x select 1)) set [4,-0.032*_forEachIndex];} forEach _y;
        } forEach _groups;
        BR90_labels=_near; BR90_labelsDue=diag_tickTime+0.15; BR90_labelChunk=BRP_chunk; BR90_labelOrigin=_origin; BR102_labelRadius=_radius;
    };
    BR102_pickRows=[];
    {
        _x params ["","_id","_o","_anchor","_offset"];
        if (isNull _o) then {continue};
        private _visual=_o getVariable ["BRV43_visual",objNull];
        if (!isNull _visual) then {_anchor=_visual} else {if (isObjectHidden _o) then {continue}; _anchor=objectParent _o; if (isNull _anchor) then {_anchor=_o};};
        private _pos=ASLToAGL ((getPosASLVisual _anchor) vectorAdd [0,0,if (isNull _visual) then {2} else {0.8}]);
        private _screen=worldToScreen _pos;
        if (count _screen!=2) then {continue};
        private _c=BRP_context get _id; if (isNil "_c") then {continue}; private _def=_c select 1;
        private _expired=(_o getVariable ["BRP_dead",false]) && {BRP_time-(_c select 4)>30000};
        if (count _def>0 && {!_expired}) then {
            private _color=[[0.4,0.85,1,0.9],[1,0.5,0.38,0.9],[0.58,0.85,0.53,0.9],[0.85,0.8,0.66,0.9]] select (((_def select 6)-1) max 0 min 3);
            if (_id==BRP_selected) then {_color=[1,0.85,0.3,1];};
            // A label is rebuilt for every tracking row on every frame, so the
            // pieces are collected and joined once instead of appended in turn.
            private _pieces=[_def select 4];
            private _v=[(_c select 3) select 0] call BRP_fnc_payload;
            if ((_pieces select 0)!="") then {
                if (_o getVariable ["BRP_dead",false]) then {_pieces pushBack " [DEAD]";} else {
                    if (count _v>=23) then {
                        if ((_v select 5)||{(_v select 2)=="INCAPACITATED"}) then {_pieces pushBack " [DOWN]";};
                        // Field 6 is ACE handcuffs in older recordings and false in new ones.
                        // Fields 7 and 8 carry the engine captive flag, which covers surrender and escort.
                        if ((_v select 6) || {(_v select 7) || {(_v select 8)}}) then {_pieces pushBack " [RESTRAINED]";};
                    };
                };
            };
            drawIcon3D ["",_color,_pos,0,0,0,(_pieces joinString ""),1,0.025,"RobotoCondensed","center",false,0,_offset];
            BR102_pickRows pushBack [_id,[_screen select 0,(_screen select 1)+_offset]];
        };
    } forEach _near;
};
("BRP_HUD" call BIS_fnc_rscLayer) cutRsc ["BRP_Overlay","PLAIN"];
waitUntil {sleep 0.001; !isNull (uiNamespace getVariable ["BRP_overlay",displayNull])};
[(uiNamespace getVariable ["BRP_overlay",displayNull]),false] call BRP_fnc_buildHud;
call BRP_fnc_visibility;
