DRL_on=false;
DRL_category=0;
DRL_look=0;
DRL_dim=35;
DRL_distance=2;
DRL_follow=true;
DRL_pins=[];
DRL_rigs=createHashMap;
DRL_palettes=parseSimpleArray loadFile "replay\portrait-palettes.sqf";
// For each key, fill and rim: azimuth from the camera, elevation, relative intensity.
DRL_patterns=[
    [[-32,27,1],[23,9,0.30],[135,26,0.58]],
    [[32,25,1],[-28,14,0.52],[-138,30,0.36]],
    [[0,38,1],[-14,4,0.48],[158,34,0.40]],
    [[-49,39,1],[29,12,0.16],[143,25,0.75]],
    [[85,16,1],[-30,8,0.09],[-131,25,0.66]]
];
DRL_fnc_cycle={
    private _looks=DRL_palettes select DRL_category select 1;
    DRL_look=(DRL_look+1) mod count _looks;
};
DRL_fnc_cleanClick={
    if (BRP_hud || {BRP_cursor} || {!DRL_on} || {DRL_teams}) exitWith {false};
    call DRL_fnc_cycle;
    true
};
DRL_fnc_drop={
    params ["_id"];
    {deleteVehicle _x} forEach (DRL_rigs get _id select 0);
    DRL_rigs deleteAt _id;
};
DRL_fnc_clear={{[_x] call DRL_fnc_drop} forEach keys DRL_rigs};
DRL_fnc_player={
    params ["_id"];
    private _record=BRP_context getOrDefault [_id,[]];
    private _def=_record param [1,[]];
    (_def param [7,false]) && {(_def param [5,-1])==0} && {!isNull (BRP_actors getOrDefault [_id,objNull])}
};
DRL_fnc_subject={
    private _choices=[];
    if (BRS_on) then {_choices pushBack BRS_actor};
    if (BRD_on) then {_choices pushBack BRD_subject};
    _choices append [DRC_subject,BRP_follow,BRP_navSelected,BRP_selected];
    private _i=_choices findIf {[_x] call DRL_fnc_player};
    if (_i>=0) then {_choices select _i} else {-1}
};
DRL_fnc_frame={
    if (DRL_teams) exitWith {call DRL_fnc_teamFrame};
    if (!DRL_on || {isNull BRP_camera} || {BRP_loading && {!BRP_streaming}}) exitWith {
        if (count DRL_rigs>0) then {call DRL_fnc_clear};
    };
    private _ids=+DRL_pins;
    if (DRL_follow) then {private _id=call DRL_fnc_subject; if (_id>=0) then {_ids pushBackUnique _id}};
    _ids=_ids select {[_x] call DRL_fnc_player && {!isObjectHidden (BRP_actors get _x)}};
    {[_x] call DRL_fnc_drop} forEach ((keys DRL_rigs)-_ids);
    private _look=DRL_palettes select DRL_category select 1 select DRL_look;
    private _pattern=DRL_patterns select (_look select 1);
    private _settings=[DRL_category,DRL_look,DRL_dim,DRL_distance];
    {
        private _id=_x;
        private _unit=BRP_actors get _id;
        private _rig=DRL_rigs getOrDefault [_id,[]];
        private _head=_unit modelToWorldVisualWorld (_unit selectionPosition "head");
        if ((_head distance (getPosASLVisual _unit))<0.05) then {_head=eyePos _unit};
        if (_rig isEqualTo []) then {
            private _lamps=[];
            for "_i" from 0 to 2 do {
                private _light="#lightpoint" createVehicleLocal (ASLToAGL _head);
                _light setLightIntensity 0;
                _light setLightUseFlare false;
                _light setLightDayLight true;
                _light setLightAmbient [0,0,0];
                _lamps pushBack _light;
            };
            _rig=[_lamps,[],0];
            DRL_rigs set [_id,_rig];
        };
        private _toCamera=(getPosASLVisual BRP_camera) vectorDiff _head;
        private _yaw=_rig select 2;
        if ((_toCamera distance2D [0,0,0])>0.15) then {
            _yaw=(_toCamera select 0) atan2 (_toCamera select 1);
            _rig set [2,_yaw];
        };
        private _dirty=((_rig select 1) isNotEqualTo _settings);
        {
            (_pattern select _forEachIndex) params ["_angle","_elev","_power"];
            private _bearing=_yaw+_angle;
            private _offset=[sin _bearing*cos _elev,cos _bearing*cos _elev,sin _elev];
            _x setPosASL (_head vectorAdd (_offset vectorMultiply DRL_distance));
            if (_dirty) then {
                _x setLightColor (_look select (2+_forEachIndex));
                _x setLightAttenuation [0,1,0,1,DRL_distance*2,DRL_distance*3+1];
                _x setLightIntensity (180*(1+DRL_distance^2)*_power*DRL_dim/100);
            };
        } forEach (_rig select 0);
        if (_dirty) then {_rig set [1,_settings]};
    } forEach _ids;
};
