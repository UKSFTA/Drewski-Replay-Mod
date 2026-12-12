DRL_teams=false; DRL_overrides=createHashMap; DRL_teamDue=-1;
DRL_teamRGB=[[0,0,0],[0.015,0.70,1],[1,0.024,0.015]];
DRL_fnc_team={
    params ["_id"];
    private _value=DRL_overrides getOrDefault [_id,-1];
    if (_value>=0) exitWith {_value};
    private _def=(BRP_context getOrDefault [_id,[]]) param [1,[]];
    private _side=_def param [6,0];
    if (_side in [1,2]) then {_side} else {0}
};
DRL_fnc_setTeam={
    params ["_id","_value"];
    if (_value<0) then {DRL_overrides deleteAt _id} else {DRL_overrides set [_id,_value]};
    DRL_teamDue=-1;
};
DRL_fnc_teamFrame={
    if (!DRL_on || {isNull BRP_camera} || {BRP_loading && {!BRP_streaming}}) exitWith {call DRL_fnc_clear; DRL_teamDue=-1};
    if (diag_tickTime>=DRL_teamDue) then {
        DRL_teamDue=diag_tickTime+0.20;
        private _ids=[];
        {
            private _id=_x;
            if !([_id] call DRL_fnc_player) then {continue};
            if (isObjectHidden _y || {([_id] call DRL_fnc_team)==0}) then {continue};
            private _p=getPosASLVisual _y;
            if ((_p distance BRP_camPos)>(viewDistance min (getObjectViewDistance select 0))) then {continue};
            if ((_p distance BRP_camPos)>55) then {
                private _screen=worldToScreen (ASLToAGL (_p vectorAdd [0,0,1]));
                if (count _screen!=2 || {(_screen select 0)<safeZoneX-0.1*safeZoneW} || {(_screen select 0)>safeZoneX+1.1*safeZoneW} || {(_screen select 1)<safeZoneY-0.1*safeZoneH} || {(_screen select 1)>safeZoneY+1.1*safeZoneH}) then {continue};
            };
            _ids pushBack _id;
            if (isNil {DRL_rigs get _id}) then {
                private _lamp="#lightpoint" createVehicleLocal (ASLToAGL _p);
                _lamp setLightIntensity 0; _lamp setLightAmbient [0,0,0];
                _lamp setLightUseFlare false; _lamp setLightDayLight true;
                DRL_rigs set [_id,[[_lamp],[],0]];
            };
        } forEach BRP_actors;
        {[_x] call DRL_fnc_drop} forEach ((keys DRL_rigs)-_ids);
    };
    {
        private _o=BRP_actors getOrDefault [_x,objNull];
        if (isNull _o) then {continue};
        private _lamp=(_y select 0) select 0;
        private _team=[_x] call DRL_fnc_team;
        private _head=_o modelToWorldVisualWorld (_o selectionPosition "head");
        private _view=vectorNormalized (BRP_camPos vectorDiff _head);
        private _reach=DRL_distance*0.65;
        _lamp setPosASL (_head vectorAdd (_view vectorMultiply _reach) vectorAdd [0,0,0.28]);
        private _settings=[_team,DRL_dim,DRL_distance];
        if ((_y select 1) isNotEqualTo _settings) then {
            _lamp setLightColor (DRL_teamRGB select _team);
            _lamp setLightAttenuation [0,1,0,1,_reach+0.65,_reach+1.55];
            _lamp setLightIntensity ((1+_reach^2)*4*DRL_dim);
            _y set [1,_settings];
        };
    } forEach DRL_rigs;
};
DRL_fnc_switchTeams={
    call DRL_fnc_clear; DRL_teams=!DRL_teams; DRL_on=true; DRL_teamDue=-1;
};
