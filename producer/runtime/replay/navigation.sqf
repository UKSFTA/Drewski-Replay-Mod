// Manual spectator navigation. Selection here never changes the director's cast.
BRP_navSelected=-1; BRP_navHistory=[]; BRP_navMessage="Double-click a player to jump and follow.";
BRP_panelChoice="players"; BRP_navSearch=""; BRP_navSort=0; BRP_navDead=false;
BRP_rosterScroll=[0,-1]; DRL_rosterScroll=[0,-1];
BRP_fnc_controlGuide={
    params ["_d","_make"];
    private _bg=["RscText",1300,"",0.025,0.09,0.52,0.605] call _make;
    _bg ctrlSetBackgroundColor [0.018,0.027,0.033,0.96];
    private _controls=[_bg];
    private _top=0.101;
    {
        _x params ["_key","_action"];
        private _heading=_action=="";
        private _label=["RscText",-1,_key,0.036,_top,0.14,0.025] call _make;
        _controls pushBack _label;
        if (_heading) then {_label ctrlSetTextColor [0.55,0.86,0.82,1]} else {
            _controls pushBack (["RscText",-1,_action,0.177,_top,0.36,0.025] call _make);
        };
        _top=_top+0.027;
    } forEach [
        ["PLAYBACK",""],["Tab / H","Open or close the menus. Show or hide the HUD."],
        ["Space","Play or pause."],["Left / Right","Seek 15 seconds back or forward."],
        ["Timeline","Drag to seek. Scroll or press + or - to zoom. Fit shows the whole round."],
        ["Playback rate","Choose 10%, 25%, 50%, 1x, 2x or 4x."],
        ["CAMERA",""],["Mouse / hold RMB","Look around. Hold RMB to orbit a ground point."],
        ["WASD / Q / Z","Move, rise or sink. Hold left Shift for more speed."],
        ["Click a label / F","Select a player. Press F to follow the selected player."],
        ["Players list","Double-click a player to follow. Jump moves once. Back restores the view."],
        ["G / J","Cycle gun or vehicle mounts. WASD and Q or Z adjust the offset."],
        ["K / C","K selects the shoulder camera, C the helmet camera. M returns to the free camera."],
        ["1 / 2 then wheel","Press 1 or 2, then turn the wheel to adjust speed or field of view."],
        ["3 / 4 then wheel","Press 3 or 4, then turn the wheel to adjust movement or look smoothing."],
        ["Vehicle mount","The wheel always adjusts the field of view."],
        ["VIEW AND LIGHTING",""],["F9 / F10","Toggle bullet highlights or grenade arcs."],
        ["V / R","Toggle night vision or restore the recorded time."],
        ["HUD hidden + click","Click to cycle looks when the portrait lights are on."],
        ["Text and lists","Type in the search and date fields. Use the arrow keys in lists."]
    ];
    _d setVariable ["BRP_helpControls",_controls];
};
BRP_fnc_navGo={
    params ["_id",["_follow",false]];
    if (BRP_loading || {BRP_seekTarget>=0}) exitWith {BRP_navMessage="Wait for the timeline to finish loading.";};
    private _o=BRP_actors getOrDefault [_id,objNull];
    if (isNull _o) exitWith {BRP_navMessage="This player is not in the replay at this time.";};
    private _c=BRP_context getOrDefault [_id,[]];
    if (count _c!=6 || {count (_c select 1)<8} || {!((_c select 1) select 7)}) exitWith {};
    BRP_navHistory pushBack [+BRP_camPos,BRP_yaw,BRP_pitch,BRP_fov];
    if (count BRP_navHistory>8) then {BRP_navHistory deleteAt 0;};
    
    call BRP_fnc_freeCamera;
    private _focus=eyePos _o; private _parent=vehicle _o;
    private _range=6;
    if (_parent!=_o) then {private _box=boundingBoxReal _parent; _range=(8 max (0.65*vectorMagnitude ((_box select 1) vectorDiff (_box select 0)))) min 80;};
    private _heading=getDir _parent;
    private _pos=_focus vectorAdd [-sin _heading*_range,-cos _heading*_range,3 max (_range*0.25)];
    _pos set [2,(_pos select 2) max ((getTerrainHeightASL _pos)+1.5)];
    private _hits=lineIntersectsSurfaces [_focus,_pos,_o,_parent,true,1,"VIEW","GEOM"];
    if (count _hits>0) then {
        private _hit=(_hits select 0) select 0;
        _pos=_hit vectorAdd ((vectorNormalized (_focus vectorDiff _hit)) vectorMultiply 0.6);
    };
    BRP_camPos=_pos; BRP_velocity=[0,0,0]; BRP_anchor=[];
    private _dir=vectorNormalized (_focus vectorDiff _pos);
    BRP_yaw=(_dir select 0) atan2 (_dir select 1); BRP_yawTarget=BRP_yaw;
    BRP_pitch=asin ((_dir select 2) max -1 min 1); BRP_pitchTarget=BRP_pitch;
    BRP_fov=0.75; BRP_fovTarget=0.75;
    BRP_follow=if (_follow) then {_id} else {-1}; BRP_followLast=if (_follow) then {getPosASLVisual _o} else {[]};
    BRP_navSelected=_id;
    BRP_navMessage=format ["%1 %2. M returns to the free camera.",if (_follow) then {"Following"} else {"Jumped to"},(_c select 1) select 4];
};
BRP_fnc_navBack={
    if (count BRP_navHistory==0) exitWith {};
    
    call BRP_fnc_freeCamera;
    private _view=BRP_navHistory deleteAt (count BRP_navHistory-1);
    _view params ["_p","_yaw","_pitch","_fov"];
    BRP_camPos=+_p; BRP_yaw=_yaw; BRP_yawTarget=_yaw; BRP_pitch=_pitch; BRP_pitchTarget=_pitch;
    BRP_fov=_fov; BRP_fovTarget=_fov; BRP_followLast=[];
    BRP_navMessage="Previous camera position restored. Replay time unchanged.";
};
BRP_fnc_panel={
    params ["_d","_panel"];
    BRP_panelChoice=_panel; _d setVariable ["BRP_panel",_panel];
    if (_panel in ["lighting","subjects"] && {isNull (_d displayCtrl 900)}) then {[_d] call BRP_fnc_lightUI;};
    {(_d displayCtrl _x) ctrlShow (_panel=="lighting");} forEach [900,901,910,911,912,913,914,915,920,921,922,923,924,930,931,932,933,940,941,942,943,944,945,946,947,948];
    {_x ctrlShow (_panel=="subjects")} forEach (_d getVariable ["DRL_controls",[]]);
    {_x ctrlShow (_panel=="controls")} forEach (_d getVariable ["BRP_helpControls",[]]);
    _d setVariable ["BRP_lightOpen",_panel=="lighting"];
    {(_d displayCtrl _x) ctrlShow (_panel=="players");} forEach [1000,1001,1002,1003,1004,1005,1006,1007,1008,1009,1010,1011,1012,1250,1251,1252,1253,1254];
    {(_d displayCtrl _x) ctrlSetBackgroundColor (if ((["players","lighting","subjects","controls"] select _forEachIndex)==_panel) then {[0.08,0.30,0.29,1]} else {[0.055,0.071,0.081,1]});} forEach [1051,1053,1056,1057];
};
BRP_fnc_navigationUI={
    params ["_d"];
    private _make={
        params ["_type","_id","_text","_x","_y","_w","_h"];
        private _c=_d ctrlCreate [_type,_id]; _c ctrlSetPosition [safeZoneX+_x*safeZoneW,safeZoneY+_y*safeZoneH,_w*safeZoneW,_h*safeZoneH];
        _c ctrlSetFontHeight (0.016*safeZoneH); _c ctrlSetText _text; _c ctrlCommit 0; _c
    };
    private _bg=["RscText",1050,"",0.025,0.025,0.61,0.044] call _make; _bg ctrlSetBackgroundColor [0.018,0.027,0.033,0.95];
    {_x params ["_id","_label","_key","_left","_width"];
        private _c=["RscButton",_id,_label,_left,0.032,_width,0.029] call _make;
        _c setVariable ["BRP_panelName",_key];
        _c ctrlAddEventHandler ["ButtonClick",{private _c=_this select 0; [ctrlParent _c,_c getVariable "BRP_panelName"] call BRP_fnc_panel;}];
    } forEach [[1051,"Players","players",0.031,0.069],[1053,"Environment","lighting",0.104,0.095],[1056,"Subject lights","subjects",0.203,0.099],[1057,"Controls","controls",0.306,0.071]];
    private _status=["RscText",1054,"",0.382,0.033,0.155,0.026] call _make; _status ctrlSetTextColor [0.65,0.78,0.8,1];
    private _free=["RscButton",1055,"Manual [M]",0.541,0.032,0.088,0.029] call _make;
    _free ctrlSetTooltip "Return to the free camera";
    _free ctrlAddEventHandler ["ButtonClick",{ call BRP_fnc_freeCamera; BRP_followLast=[]; BRP_navMessage="Free camera. Use WASD to move. Press Q to rise and Z to sink.";}];
    private _panel=["RscText",1000,"",0.025,0.09,0.29,0.572] call _make; _panel ctrlSetBackgroundColor [0.018,0.027,0.033,0.96];
    private _title=["RscText",1001,"PLAYERS",0.037,0.101,0.21,0.027] call _make; _title ctrlSetTextColor [0.55,0.86,0.82,1];
    private _refresh=["RscButton",1002,"Refresh",0.248,0.103,0.055,0.025] call _make;
    _refresh ctrlSetTooltip "Sort again by the distance from the camera. The order stays steady while you select a player.";
    _refresh ctrlAddEventHandler ["ButtonClick",{private _d=ctrlParent (_this select 0); _d setVariable ["BRP_navNext",0]; _d setVariable ["BRP_navForce",true];}];
    ["RscText",1012,"Search",0.037,0.14,0.065,0.03] call _make;
    private _search=["RscEdit",1003,BRP_navSearch,0.105,0.14,0.198,0.03] call _make; _search ctrlSetTooltip "Search player name. Clear this field to show everyone.";
    _search ctrlAddEventHandler ["KeyUp",{BRP_navSearch=ctrlText (_this select 0); (ctrlParent (_this select 0)) setVariable ["BRP_navNext",0];}];
    private _sort=["RscCombo",1004,"",0.037,0.18,0.165,0.028] call _make;
    {_sort lbAdd _x;} forEach ["Closest to camera","Player name"]; _sort lbSetCurSel BRP_navSort;
    _sort ctrlAddEventHandler ["LBSelChanged",{BRP_navSort=_this select 1;private _d=ctrlParent (_this select 0);_d setVariable ["BRP_navNext",0];_d setVariable ["BRP_navForce",true];}];
    private _dead=["RscButton",1005,"Living only",0.21,0.18,0.093,0.028] call _make;
    _dead ctrlSetTooltip "Show dead players as well as living and downed players.";
    _dead ctrlAddEventHandler ["ButtonClick",{BRP_navDead=!BRP_navDead;(ctrlParent (_this select 0)) setVariable ["BRP_navNext",0];}];
    private _list=["RscListbox",1006,"",0.037,0.219,0.266,0.205] call _make;
    _list ctrlSetBackgroundColor [0.025,0.04,0.048,1]; _list ctrlSetTooltip "Select a player, then press Jump or Follow. A double-click jumps and follows. The distance is from your camera.";
    _list ctrlAddEventHandler ["LBSelChanged",{private _c=_this select 0;if (!((ctrlParent _c) getVariable ["BRP_navSync",false]) && {(_this select 1)>=0}) then {BRP_navSelected=_c lbValue (_this select 1);};}];
    _list ctrlAddEventHandler ["LBDblClick",{private _c=_this select 0;private _row=_this select 1;if (_row>=0) then {[_c lbValue _row,true] call BRP_fnc_navGo;};}];
    {private _c=["RscButton",1007+_forEachIndex,_x,0.037+_forEachIndex*0.091,0.435,0.084,0.03] call _make;
        _c ctrlAddEventHandler ["ButtonClick",[{[BRP_navSelected,false] call BRP_fnc_navGo;},{[BRP_navSelected,true] call BRP_fnc_navGo;},{call BRP_fnc_navBack;}] select _forEachIndex];
    } forEach ["Jump","Follow","Back"];
    private _hint=["RscText",1010,"Select a player. Double-click to jump + follow.",0.037,0.475,0.266,0.025] call _make; _hint ctrlSetFontHeight (0.013*safeZoneH); _hint ctrlSetTextColor [0.65,0.78,0.8,1];
    private _message=["RscText",1011,"",0.037,0.505,0.266,0.025] call _make; _message ctrlSetFontHeight (0.013*safeZoneH);
    {private _b=["RscButton",1250+_forEachIndex,_x,0.037+0.09*_forEachIndex,0.547,0.086,0.03] call _make;
       _b setVariable ["DRC_mode",["gun","vehicle","walk"] select _forEachIndex];
       _b ctrlAddEventHandler ["ButtonClick",{if ([(_this select 0) getVariable "DRC_mode"] call DRC_fnc_mode) then {closeDialog 0}}];
    } forEach ["Gun [G]","Vehicle [J]","Shoulder [K]"];
    ["RscText",1253,"Shoulder motion",0.037,0.597,0.123,0.027] call _make;
    private _s=["RscXSliderH",1254,"",0.161,0.598,0.141,0.025] call _make;
    _s sliderSetRange [0,200]; _s sliderSetSpeed [5,20]; _s sliderSetPosition (100*DRC_motion);
    _s ctrlAddEventHandler ["SliderPosChanged",{DRC_motion=round (_this select 1)/100}];
    [_d,_make] call BRP_fnc_controlGuide;
    _d displayAddEventHandler ["Unload",{
        params ["_d"];
        {private _c=_d displayCtrl _x;if (!isNull _c && {lbSize _c>0}) then {
            if (_x==1006) then {BRP_rosterScroll=ctrlScrollValues _c} else {DRL_rosterScroll=ctrlScrollValues _c};
        }} forEach [1006,1212];
    }];
    _d setVariable ["BRP_navNext",0]; [_d,BRP_panelChoice] call BRP_fnc_panel;
};
BRP_fnc_navigationFrame={
    params ["_d"];
    private _follow=BRP_actors getOrDefault [BRP_follow,objNull];
    private _mode=if (BRP_follow>=0) then {if (isNull _follow) then {"Waiting for player"} else {"Following"}} else {"Free camera"};
    private _status=_d displayCtrl 1054;
    if (DRC_mode!="free") then {_mode=DRC_label};
    if (DRC_mode in ["gun","vehicle"] && {DRC_mountWaiting}) then {_mode="Waiting for mount"};
    if ((ctrlText _status)!=_mode) then {_status ctrlSetText _mode;};
    if ((_d getVariable ["BRP_panel",""])!="players") exitWith {};
    (_d displayCtrl 1253) ctrlSetText format ["Motion  %1%2",round (100*DRC_motion),"%"];
    (_d displayCtrl 1005) ctrlSetText (if (BRP_navDead) then {"All states"} else {"Living only"});
    private _o=BRP_actors getOrDefault [BRP_navSelected,objNull];
    private _valid=BRP_navSelected in (_d getVariable ["BRP_navIds",[]]) && {!isNull _o} && {!BRP_loading} && {BRP_seekTarget<0};
    {(_d displayCtrl _x) ctrlEnable _valid;} forEach [1007,1008];
    (_d displayCtrl 1009) ctrlEnable (count BRP_navHistory>0);
    (_d displayCtrl 1011) ctrlSetText BRP_navMessage; (_d displayCtrl 1011) ctrlSetTooltip BRP_navMessage;
    if (diag_tickTime<(_d getVariable ["BRP_navNext",0]) || {BRP_loading}) exitWith {};
    _d setVariable ["BRP_navNext",diag_tickTime+0.75];
    private _rows=[]; private _needle=toLower BRP_navSearch;
    {private _c=BRP_context getOrDefault [_x,[]];if (count _c==6) then {private _def=_c select 1;
        if (count _def>=8 && {_def select 7} && {(_def select 5)==0} && {BRP_navDead || {!(_y getVariable ["BRP_dead",false])}} && {_needle=="" || {(toLower (_def select 4)) find _needle>=0}}) then {
            private _dist=BRP_camPos distance (getPosASLVisual _y);
            _rows pushBack [if (BRP_navSort==0) then {_dist} else {toLower (_def select 4)},_x,_def select 4,_dist,_y];
        };
    };} forEach BRP_actors;
    _rows sort true;
    private _list=_d displayCtrl 1006;
    private _ids=_rows apply {_x select 1};
    private _old=_d getVariable ["BRP_navIds",[]];
    if (BRP_navSort==0 && {!(_d getVariable ["BRP_navForce",false])}) then {_ids=(_old select {_x in _ids})+(_ids-_old);};
    private _scroll=ctrlScrollValues _list;
    private _rebuilt=!(_ids isEqualTo _old);
    if (_rebuilt && {count _old>0}) then {BRP_rosterScroll=_scroll};
    _d setVariable ["BRP_navForce",false];_d setVariable ["BRP_navSync",true];
    if !(_ids isEqualTo _old) then {lbClear _list;{private _i=_list lbAdd "";_list lbSetValue [_i,_x];} forEach _ids;_d setVariable ["BRP_navIds",_ids];};
    {private _id=_x;private _r=_rows select (_rows findIf {(_x select 1)==_id});_r params ["_sort","_entity","_name","_distance","_actor"];
        private _state=if (_actor getVariable ["BRP_dead",false]) then {"DEAD"} else {if (!isNull objectParent _actor) then {"IN VEHICLE"} else {"ON FOOT"}};
        _list lbSetText [_forEachIndex,format ["%1   |   %2 m   |   %3",_name,round _distance,_state]];
    } forEach _ids;
    private _selectedRow=_ids find BRP_navSelected;
    if (lbCurSel _list!=_selectedRow) then {_list lbSetCurSel _selectedRow;};
    if (_rebuilt) then {_list ctrlSetScrollValues (if (count _old>0) then {_scroll} else {BRP_rosterScroll});};
    _d setVariable ["BRP_navSync",false];
    (_d displayCtrl 1001) ctrlSetText format ["PLAYERS  /  %1",count _ids];
    (_d displayCtrl 1010) ctrlSetText (if (count _ids==0) then {"No matching players at this replay time."} else {"Distance from camera. Double-click: jump + follow."});
};
