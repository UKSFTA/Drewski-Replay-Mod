// Range decisions use recorded coordinates. A frozen object may since have moved
// kilometres or boarded a different vehicle. Keep navigation proxies current.
BR102_near=[];
BR102_vehicles=[];
BR102_range=0;
BR102_due=-1;
BR102_pins=[];
BR102_origin=[0,0,0];
BR102_chunk=-2;
BR102_fnc_refreshRange={
    // A server has no camera, so the near list is centred on the replay origin.
    private _cam=if (missionNamespace getVariable ["BRP_headless",false]) then {BRP_origin} else {getPosASL BRP_camera};
    private _radius=(viewDistance min (getObjectViewDistance select 0)) max 1;
    if (isMultiplayer && {!isServer} && {diag_tickTime>=(missionNamespace getVariable ["BR102_settingsDue",0])}) then {
        BR102_settingsDue=diag_tickTime+1;
        private _settings=[viewDistance,getObjectViewDistance select 0];
        if (_settings isNotEqualTo (missionNamespace getVariable ["BR102_sentSettings",[]])) then {
            BR102_sentSettings=_settings;
            [_settings select 0,_settings select 1,[]] remoteExecCall ["BR102_fnc_viewerSettings",2];
        };
    };
    private _pin=[DRC_subject,BRP_navSelected,BRS_actor,BRS_partner,BRP_follow,BRP_selected,if (BRD_on) then {BRD_subject} else {-1}];
    if (diag_tickTime<BR102_due && {BR102_chunk==BRP_chunk} && {_radius==BR102_range} && {(_cam distanceSqr BR102_origin)<1600} && {_pin isEqualTo BR102_pins}) exitWith {};
    BR102_due=diag_tickTime+0.25; BR102_range=_radius; BR102_chunk=BRP_chunk; BR102_origin=_cam; BR102_pins=_pin;
    private _pinned=+_pin;
    {private _subject=BRP_actors getOrDefault [_x,objNull]; if (isNull _subject) then {continue}; private _parent=objectParent _subject; if (!isNull _parent) then {_pinned pushBack (_parent getVariable ["BRP_id",-1]);};} forEach _pin;
    private _near=[];private _vehicles=[];
    {
        _x params ["_kind","_id","_o"];
        private _c=BRP_context getOrDefault [_id,[]];
        if (count _c!=6 || {isNull _o}) then {continue};
        private _pose=_c select 2;
        if (count _pose<4) then {continue};
        private _parent=objectParent _o;
        private _hostId=if (isNull _parent) then {-1} else {_parent getVariable ["BRP_id",-1]};
        private _host=BRP_context getOrDefault [_hostId,[]];
        private _location=_pose;
        if (count _host==6 && {count (_host select 2)>=4}) then {_location=_host select 2;};
        private _pos=_location select 3;
        if (BRP_positionReference=="ATL") then {_pos=ATLToASL _pos;};
        private _d2=_pos distanceSqr _cam;
        private _asleep=_o getVariable ["BR102_asleep",false];
        // Wake before the visibility edge, sleep slightly farther out to avoid chatter.
        private _guard=if (_asleep) then {50} else {100};
        private _limit=_radius+_guard;
        if (_d2>_limit*_limit && {!(_id in _pinned)} && {_hostId<0 || {!(_hostId in _pinned)}}) then {
            if (!_asleep) then {
                _o setVariable ["BR102_asleep",true];
                if (_kind==0) then {if (_o getVariable ["BRP_nativePower",false]) then {[_o] call BRP_fnc_stopPowertrain;}; _o setVariable ["BRP_powerStamp",[]]; [_o] call BRP_fnc_stopEngineAudio;};
                _o enableSimulation false; _o setVariable ["BRP_simActive",false];
            };
            if (isNull _parent && {((_o getVariable ["BR102_proxy",[]]) isNotEqualTo _pos)}) then {
                if (count _pose>=12) then {_o setPosWorld (_pose select 11);} else {_o setPosASL _pos;};
                private _wreck=_o getVariable ["BRP_vehicleVisual",objNull];
                if (!isNull _wreck) then {_wreck setPosWorld (getPosWorld _o);};
                _o setVariable ["BR102_proxy",_pos];
            };
        } else {
            if (_asleep) then {
                _o setVariable ["BR102_asleep",false]; _o setVariable ["BR102_proxy",nil];
                _o setVariable ["BRP_poseTime",-1]; _o setVariable ["BRP_vehicleFilterState",[]];
                _o setVariable ["BRP_powerNext",-1];
            };
            _near pushBack [_kind,_id,_o,_d2,_id in _pinned];
            if (_kind==0) then {_vehicles pushBack _o;};
        };
    } forEach BRP_renderOrder;
    BR102_near=_near; BR102_vehicles=_vehicles;
};
