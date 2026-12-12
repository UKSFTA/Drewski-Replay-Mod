// Dedicated one-spectator service. Read only this mission's numbered chunks.
// Requests are coalesced and only a small list of event indices goes on the wire.
if (!isDedicated || {!isNil "BR102_serverCount"}) exitWith {};
call compile preprocessFileLineNumbers "replay\read117.sqf";
call compile preprocessFileLineNumbers "replay\cue-tracks.sqf";
setTimeMultiplier 0.1;
private _manifest=parseSimpleArray loadFile "replay\manifest.sqf";
if (count _manifest<10) exitWith {};
BR102_serverCount=_manifest select 5;
BR102_serverInterval=_manifest select 4;
diag_log format ["Drewski Replay Mod dedicated replay ready world=%1 chunks=%2",worldName,BR102_serverCount];
BR102_serverRequest=[];
BR102_fnc_viewerSettings={
    if (!isDedicated || {!isRemoteExecuted} || {isRemoteExecutedJIP}) exitWith {};
    private _sender=remoteExecutedOwner;
    if (_sender<=2 || {(allPlayers findIf {owner _x==_sender})<0}) exitWith {};
    params [["_view",0,[0]],["_objects",0,[0]],["_sky",[],[[]]]];
    if (_view>0 && {_objects>0}) then {
        setViewDistance (_view min 40000); setObjectViewDistance (_objects min _view min 40000);
    };
    if (count _sky==8) then {
        _sky params ["_date","_cloud","_rain","_fog","_wind","_waves","_lightning","_snap"];
        if !(_date isEqualTypeParams [0,0,0,0,0] && {_fog isEqualType 0 || {_fog isEqualType [] && {_fog isEqualTypeParams [0,0,0]}}} && {_wind isEqualTypeParams [0,0]} && {_snap isEqualType true} && {[_cloud,_rain,_waves,_lightning] isEqualTypeParams [0,0,0,0]}) exitWith {};
        if (date isNotEqualTo _date) then {setDate _date;};
        private _seconds=[5, 0] select (_snap);
        _seconds setOvercast _cloud; if (_snap) then {forceWeatherChange;};
        _seconds setFog _fog; _seconds setRain _rain; setWind [_wind select 0,_wind select 1,true];
        _seconds setWaves _waves; _seconds setLightnings _lightning;
    };
};
BR102_fnc_requestSeek={
    if (!isDedicated || {!isRemoteExecuted} || {isRemoteExecutedJIP}) exitWith {};
    private _sender=remoteExecutedOwner;
    if (_sender<=2 || {(allPlayers findIf {owner _x==_sender})<0}) exitWith {};
    params [["_generation",-1,[0]],["_chunk",-1,[0]],["_time",-1,[0]]];
    if (_generation<0 || {_chunk<0 || {_chunk>=BR102_serverCount}} || {floor (_time/BR102_serverInterval)!=_chunk}) exitWith {};
    BR102_serverRequest=[_sender,_generation,_chunk,_time];
};
BR102_fnc_seekPlan={
    params ["_packet","_t"];
    private _latest=createHashMap; private _keep=[]; private _lastIndex=-1;
    {
        _x params ["_idx","_row"];
        if ((_row select 1)>_t) exitWith {};
        _lastIndex=_lastIndex max _idx;
        switch (_row select 0) do {
            case "s": {_latest set [str [_row select 2,_row select 3],_idx];};
            case "g"; case "k"; case "a"; case "e": {_keep pushBack _idx;};
        };
    } forEach (_packet select 6);
    private _elapsed=_t-(_packet select 2);
    {
        private _lastPose=-1;
        {
            {
                if ((_x select 1)>_elapsed) exitWith {};
                _lastPose=_lastPose max (_x select 0);
            } forEach (_x select 2);
        } forEach (_x select 1);
        if (_lastPose>=0) then {_lastIndex=_lastIndex max _lastPose; _keep pushBack _lastPose;};
    } forEach (_packet select 7);
    {_keep pushBack _y;} forEach _latest;
    _keep sort true;
    [_lastIndex+1,_keep]
};
[] spawn {
    private _last=-1; private _packet=[];
    while {true} do {
        private _request=[];
        isNil {_request=BR102_serverRequest; BR102_serverRequest=[];};
        if (count _request==4) then {
            _request params ["_sender","_gen","_index","_t"];
            if (_last!=_index) then {
                _packet=parseSimpleArray ([format ["chunks\%1.sqf",_index]] call BR116_fnc_readPage);
        _packet=[_packet,true] call DRM362_fnc_expandTracks;
                _last=_index;
            };
            if ((_packet param [0,""]) isEqualTo "BT83") then {
                private _plan=[_packet,_t] call BR102_fnc_seekPlan;
                if (BR102_serverRequest isEqualTo []) then {
                    [_gen,_index,_t,_plan select 0,_plan select 1] remoteExecCall ["BR102_fnc_receiveSeek",_sender];
                };
            };
        };
        uiSleep 0.05;
    };
};

// The only playable slot is the observer. Release client-owned global groups and
// units with the session instead of letting them migrate into the next viewing.
// The handler states the departing unit but not its owner id, and the player is
// still listed in allPlayers while it runs, so the release and the end test wait
// a moment for the session to be given up. A mission that still has a viewer
// keeps running, and a server that has never had one is never touched: this
// handler only runs on a disconnect.
BR102_defaultView=viewDistance;
BR102_defaultObjectView=objectViewDistance;
addMissionEventHandler ["HandleDisconnect",{
    params ["_unit","_id"];
    [_unit,_id] spawn {
        params ["_unit","_id"];
        sleep 2;
        // Release what the session owned, so nothing it created is driven by the
        // next viewing. Its group goes with its units; a group that still holds
        // another unit is left alone.
        if (!isNull _unit) then {
            private _group=group _unit;
            if (isNull _group) then {
                deleteVehicle _unit;
            } else {
                {if (!isNull _x) then {deleteVehicle _x;};} forEach (units _group);
                if ((units _group) isEqualTo []) then {deleteGroup _group;};
            };
        };
        // Forget what the session asked for and what it changed: the seek request
        // it left queued, and the view distances it stated. Date and weather are
        // restated by every viewing and by the replay's own environment.
        BR102_serverRequest=[];
        setViewDistance BR102_defaultView;
        setObjectViewDistance BR102_defaultObjectView;
        // The mission ends only when no viewer is left, and it states why.
        if (allPlayers isEqualTo []) then {
            diag_log format ["Drewski Replay Mod dedicated replay: client %1 left, no viewers remain, ending",_id];
            endMission "END1";
        } else {
            diag_log format ["Drewski Replay Mod dedicated replay: client %1 left, %2 viewer(s) remain",_id,count allPlayers];
        };
    };
    false
}];
