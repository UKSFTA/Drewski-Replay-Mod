DRL_fnc_fillLooks={
    params ["_d"];
    private _combo=_d displayCtrl 1205;
    lbClear _combo;
    {_combo lbAdd (_x select 0)} forEach (DRL_palettes select DRL_category select 1);
    _combo lbSetCurSel DRL_look;
};
DRL_fnc_pin={
    params ["_d"];
    if (DRL_teams) exitWith {};
    private _list=_d displayCtrl 1212;
    private _row=lbCurSel _list;
    if (_row<0) exitWith {};
    private _id=_list lbValue _row;
    if (_id in DRL_pins) then {DRL_pins=DRL_pins-[_id]} else {DRL_pins pushBack _id};
    _d setVariable ["DRL_due",0];
};
DRL_fnc_buildPanel={
    params ["_d"];
    private _controls=[];
    private _make={
        params ["_type","_id","_label","_xPos","_yPos","_w","_h"];
        private _c=_d ctrlCreate [_type,_id];
        _c ctrlSetPosition [safeZoneX+(_xPos-0.297)*safeZoneW,safeZoneY+_yPos*BRP_gridH,_w*safeZoneW,_h*BRP_gridH];
        _c ctrlSetFontHeight (BRP_fontPanel*BRP_gridH);
        if (_label!="") then {_c ctrlSetText _label};
        _c ctrlCommit 0;
        _controls pushBack _c;
        _c
    };
    private _bg=["RscText",1200,"",0.322,2.25,0.295,15.05] call _make;
    _bg ctrlSetBackgroundColor [0.018,0.026,0.032,0.96];
    private _title=["RscText",1201,"LIGHTING",0.334,2.32,0.162,1.5] call _make; _title ctrlSetFontHeight (BRP_fontHeading*BRP_gridH);
    _title ctrlSetTextColor [0.55,0.86,0.82,1];
    private _toggle=["RscButton",1202,"",0.514,2.45,0.09,1.2] call _make;
    _toggle ctrlAddEventHandler ["ButtonClick",{
        DRL_on=!DRL_on;
        if (!DRL_on) then {call DRL_fnc_clear};
        (ctrlParent (_this select 0)) setVariable ["DRL_due",0];
    }];
    ["RscText",1203,"Palette",0.334,3.89,0.06,1.0] call _make;
    private _category=["RscCombo",1204,"",0.404,3.89,0.2,1.0] call _make;
    {_category lbAdd (_x select 0)} forEach DRL_palettes;
    _category lbSetCurSel DRL_category;
    ["RscText",1216,"Look",0.334,4.96,0.06,1.0] call _make;
    private _look=["RscCombo",1205,"",0.404,4.96,0.2,1.0] call _make;
    [_d] call DRL_fnc_fillLooks;
    _category ctrlAddEventHandler ["LBSelChanged",{
        params ["_ctrl","_row"];
        if (_row>=0) then {DRL_category=_row;DRL_look=0;[ctrlParent _ctrl] call DRL_fnc_fillLooks};
    }];
    _look ctrlAddEventHandler ["LBSelChanged",{if ((_this select 1)>=0) then {DRL_look=_this select 1}}];
    {
        _x params ["_id","_row","_min","_max","_step","_value","_fn"];
        ["RscText",_id,"",0.334,_row,0.135,1.0] call _make;
        private _bar=["RscXSliderH",_id+1,"",0.475,_row,0.129,1.0] call _make;
        _bar sliderSetRange [_min,_max]; _bar sliderSetSpeed [_step,5*_step]; _bar sliderSetPosition _value;
        _bar ctrlAddEventHandler ["SliderPosChanged",_fn];
    } forEach [
        [1206,6.03,5,100,1,DRL_dim,{DRL_dim=round (_this select 1);(ctrlParent (_this select 0)) setVariable ["DRL_due",0]}],
        [1208,7.10,0.75,6,0.05,DRL_distance,{DRL_distance=_this select 1;(ctrlParent (_this select 0)) setVariable ["DRL_due",0]}]
    ];
    private _follow=["RscButton",1210,"",0.334,8.17,0.27,1.0] call _make;
    _follow ctrlSetTooltip "Also light the player framed by the director, followed by the camera, or selected in the replay.";
    _follow ctrlAddEventHandler ["ButtonClick",{DRL_follow=!DRL_follow;(ctrlParent (_this select 0)) setVariable ["DRL_due",0]}];
    ["RscText",1211,"Players at playhead",0.334,9.24,0.158,1.0] call _make;
    private _pin=["RscButton",1213,"Pin / unpin",0.503,9.24,0.101,1.0] call _make;
    _pin ctrlAddEventHandler ["ButtonClick",{[ctrlParent (_this select 0)] call DRL_fnc_pin}];
    private _list=["RscListbox",1212,"",0.334,10.31,0.27,3.0] call _make;
    _list ctrlSetBackgroundColor [0.025,0.04,0.048,1];
    _list ctrlSetTooltip "Double-click to pin or unpin a player. Pinned players stay lit when camera selection changes.";
    _list ctrlAddEventHandler ["LBDblClick",{[ctrlParent (_this select 0)] call DRL_fnc_pin}];
    _list ctrlAddEventHandler ["LBSelChanged",{params ["_c","_i"];if (_i>=0 && {!((ctrlParent _c) getVariable ["DRL_syncList",false])}) then {DRL_listSelected=_c lbValue _i}}];
    ["RscText",1214,"",0.334,13.38,0.27,0.8] call _make;
    ["RscText",1215,"HUD hidden: click for the next look",0.334,14.25,0.27,0.8] call _make;
    private _teams=["RscButton",1220,"Team colors",0.334,15.12,0.27,1.0] call _make;
    _teams ctrlSetTooltip "Automatically light BLUFOR cyan and OPFOR red. Press again for portrait lighting.";
    _teams ctrlAddEventHandler ["ButtonClick",{call DRL_fnc_switchTeams; (ctrlParent (_this select 0)) setVariable ["DRL_due",0]}];
    {private _b=["RscButton",1221+_forEachIndex,_x,0.334+0.068*_forEachIndex,16.19,0.065,1.0] call _make;
        _b setVariable ["DRL_assignment",[-1,1,2,0] select _forEachIndex];
        _b ctrlAddEventHandler ["ButtonClick",{private _b=_this select 0;private _d=ctrlParent _b;private _l=_d displayCtrl 1212;private _i=lbCurSel _l;
            if (_i>=0) then {[_l lbValue _i,_b getVariable "DRL_assignment"] call DRL_fnc_setTeam;_d setVariable ["DRL_due",0]};}];
    } forEach ["Auto","Cyan","Red","Unlit"];
    _d setVariable ["DRL_controls",_controls];
};
DRL_fnc_panelFrame={
    params ["_d"];
    if (diag_tickTime<(_d getVariable ["DRL_due",0])) exitWith {};
    _d setVariable ["DRL_due",diag_tickTime+0.5];
    (_d displayCtrl 1202) ctrlSetText (["Lights: Off","Lights: On"] select DRL_on);
    (_d displayCtrl 1206) ctrlSetText format ["Dimmer %1%2",DRL_dim,"%"];
    (_d displayCtrl 1208) ctrlSetText format ["Distance %1 m",DRL_distance toFixed 2];
    (_d displayCtrl 1210) ctrlSetText (["Follow current subject: Off","Follow current subject: On"] select DRL_follow);
    private _list=_d displayCtrl 1212;
    if (BRP_loading || {BRP_seekTarget>=0}) exitWith {};
    private _rows=[];
    {if ([_x] call DRL_fnc_player) then {_rows pushBack [(BRP_context get _x select 1) select 4,_x]}} forEach keys BRP_actors;
    _rows sort true;
    private _known = _d getVariable ["DRL_rows",[]];
    if (_rows isNotEqualTo _known) then {
        private _id=missionNamespace getVariable ["DRL_listSelected",-1];
        private _scroll=if (lbSize _list>0) then {ctrlScrollValues _list} else {DRL_rosterScroll};
        DRL_rosterScroll=_scroll;
        _d setVariable ["DRL_syncList",true];
        lbClear _list;
        {_x params ["_name","_pid"];private _i=_list lbAdd _name;_list lbSetValue [_i,_pid];if (_pid==_id) then {_list lbSetCurSel _i}} forEach _rows;
        _d setVariable ["DRL_rows",_rows];
        _list ctrlSetScrollValues _scroll;
        _d setVariable ["DRL_syncList",false];
    };
    { _x params ["_name","_id"]; _list lbSetText [_forEachIndex,(if (DRL_teams) then {(["[Unlit]  ","[Cyan]  ","[Red]  "] select ([_id] call DRL_fnc_team))} else {["", "[Pinned]  "] select (_id in DRL_pins)})+_name]; } forEach _rows;
    (_d displayCtrl 1213) ctrlEnable (lbCurSel _list>=0);
    (_d displayCtrl 1220) ctrlSetText (["Team colors: Off","Team colors: On"] select DRL_teams);
    {(_d displayCtrl _x) ctrlEnable (!DRL_teams)} forEach [1204,1205,1210];
    (_d displayCtrl 1213) ctrlEnable (!DRL_teams && {lbCurSel _list>=0});
    {(_d displayCtrl _x) ctrlEnable (DRL_teams && {lbCurSel _list>=0})} forEach [1221,1222,1223,1224];
    (_d displayCtrl 1215) ctrlSetText (["HUD hidden: left-click for next look", "Pick a player to override the color."] select (DRL_teams));
    (_d displayCtrl 1214) ctrlSetText (if (DRL_teams) then {"BLUFOR / cyan     OPFOR / red"} else {if (DRL_on && {count DRL_rigs==0}) then {"Select or pin a player to light."} else {format ["%1 pinned  /  %2 lit",count DRL_pins,count DRL_rigs]}});
};
