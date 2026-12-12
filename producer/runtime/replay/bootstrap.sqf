BRD_on=false; BRS_on=false; BRS_actor=-1; BRS_partner=-1;
BRP_fnc_freeCamera={
    if (DRC_mode!="free") then {
        private _v=vectorDir BRP_camera; BRP_yaw=(_v select 0) atan2 (_v select 1); BRP_pitch=asin ((_v select 2) max -1 min 1);
        DRC_mode="free"; DRC_subject=-1; DRC_host=objNull; DRC_label="";
    };
    BRP_velocity=[0,0,0]; BRP_anchor=[]; BRP_follow=-1;
    BRP_yawTarget=BRP_yaw; BRP_pitchTarget=BRP_pitch; BRP_fovTarget=BRP_fov;
};
waitUntil {sleep 0.05; !isNull player && {!isNull findDisplay 46}};
call compile preprocessFileLineNumbers "replay\read117.sqf";
call compile preprocessFileLineNumbers "replay\cue-tracks.sqf";
BRP_manifest = parseSimpleArray loadFile "replay\manifest.sqf";
if (!(count BRP_manifest in [10,11,12]) || {(BRP_manifest select 0) != 1} || {toLower (BRP_manifest select 1) != toLower worldName}) exitWith {hint "Drewski Replay Mod: missing/unsupported replay data or wrong terrain.";};
BRV4_objects=[];
// Optional static scenery; older recordings contain an empty or absent snapshot.
if (fileExists "replay\mission-objects.sqf") then {
    private _rows = parseSimpleArray (["mission-objects.sqf"] call BR116_fnc_readPage);
    private _made = 0;
    private _hidden = 0;
    private _hiddenMissing = 0;
    private _visibleTotal = 0;
    {
        _x params ["_class","_model","_simple","_pos","_dir","_up","_scale"];
        if (_class == "#hiddenTerrain") then {
            private _match = objNull;
            private _best = 0.25;
            {
                private _candidate = _x;
                if (toLower ((getModelInfo _candidate) param [1,""]) == toLower _model) then {
                    private _distance = (getPosWorld _candidate) vectorDistance _pos;
                    if (_distance <= _best) then {_best = _distance; _match = _candidate;};
                };
            } forEach (nearestTerrainObjects [_pos,[],5,false,true]);
            if (!isNull _match) then {
                _match hideObject true;
                _hidden = _hidden + 1;
            } else {
                _hiddenMissing = _hiddenMissing + 1;
                diag_log format ["DREWSKI_HIDDEN_TERRAIN|missing=%1|%2",_model,_pos];
            };
        } else {
        _visibleTotal = _visibleTotal + 1;
        private _o = objNull;
        if (!_simple && {isClass (configFile >> "CfgVehicles" >> _class)}) then {
            _o = createVehicleLocal [_class,[0,0,0],[],0,"CAN_COLLIDE"];
        };
        if (isNull _o && {_model != ""}) then {
            _o = createSimpleObject [_model,_pos,true];
        };
        if (!isNull _o) then {
            _o enableSimulation false;
            _o allowDamage false;
            _o setObjectScale _scale;
            _o setVectorDirAndUp [_dir,_up];
            _o setPosWorld _pos;
            BRV4_objects pushBack _o;
            _made = _made + 1;
        } else {diag_log format ["DREWSKI_MISSION_OBJECTS|missing=%1|%2",_class,_model];};
        };
    } forEach _rows;
    diag_log format ["DREWSKI_MISSION_OBJECTS|restored=%1/%2",_made,_visibleTotal];
    diag_log format ["DREWSKI_HIDDEN_TERRAIN|restored=%1|missing=%2",_hidden,_hiddenMissing];
};
BRP_positionReference=BRP_manifest param [10,"ASL"];
if (!(BRP_positionReference in ["ASL","ATL"])) exitWith {hint "Drewski Replay Mod: unsupported position reference.";};
// Real recordings are ASL. Explicit ATL fixtures resolve terrain at each sampled XY.
BRP_fnc_worldPosition={params ["_p"]; if (BRP_positionReference=="ATL") then {ATLToASL _p} else {+_p}};
BRP_duration = BRP_manifest select 3;
BRP_interval = BRP_manifest select 4;
BRP_origin = [BRP_manifest select 7] call BRP_fnc_worldPosition;
diag_log format ["Drewski Replay Mod coordinate reference: %1; origin ASL: %2; terrain ASL: %3",BRP_positionReference,BRP_origin,getTerrainHeightASL BRP_origin];
call compile preprocessFileLineNumbers "replay\building-states-runtime.sqf";
BRP_time = 0; BRP_rates=[0.1,0.25,0.5,1,2,4]; BRP_rate = 1; BRP_timeRemainder=0; BRP_playing = false; BRP_loading = true; BRP_running = true;
BRP_hud = true; BRP_cursor = false; BRP_selected = -1; BRP_follow = -1;
BRP_context = createHashMap; BRP_actors = createHashMap; BRP_tracks = createHashMap; BRP_payloads = createHashMap;
BR89_patrol=[]; BR89_helis=[];
BR89_floods=[]; BR89_startedRigs=createHashMap;
BR89_fnc_startLampRig={
    params ["_name"];
    if (BR89_startedRigs getOrDefault [_name,false]) exitWith {};
    BR89_startedRigs set [_name,true];
    [] execVM (format ["replay\lamp-%1.sqf",_name]);
};
BRP_missing = []; BRP_events = []; BRP_eventIndex = 0; BRP_chunk = -1; BRP_seekRequest = 0;
BRP_seekAdvance = false; BRP_streaming=false;
// Normal chunk streaming is not a user seek: preserve engines and audio.
BRP_fnc_transportLive={BRP_playing && {(!BRP_loading || {BRP_streaming})} && {BRP_seekRequest<0 || {BRP_seekAdvance}}};
BRP_prepared = []; BRP_prefetchFailed = -1;
BRP_seekTarget=-1; BRP_seekDeadline=0; BRP_seekGeneration=0;
BRP_fnc_cursorTime={[BRP_time, BRP_seekTarget] select (BRP_seekTarget>=0)};
BRP_fnc_seek = {
    params ["_t",["_advance",false]];
    BRP_seekRequest=_t max 0 min BRP_duration; BRP_seekAdvance=_advance;
    if (_advance) then {BRP_seekDeadline=0;} else {
        BRP_seekTarget=BRP_seekRequest; BRP_seekDeadline=diag_tickTime+0.25;
        BRP_seekGeneration=BRP_seekGeneration+1;
    };
};
BRP_window = [0,BRP_duration max 1]; BRP_keys = createHashMap; BRP_status = "Loading replay";
BRP_groups = [createGroup [west,false],createGroup [east,false],createGroup [independent,false],createGroup [civilian,false]];
player allowDamage false; player hideObject true; player enableSimulation false;
removeAllWeapons player; enableSentences false; showHUD false; showChat false; showCinemaBorder false;
if (isServer) then {setTimeMultiplier 0.1;};
call compile preprocessFileLineNumbers "replay\audio.sqf";
call compile preprocessFileLineNumbers "replay\speech.sqf";
call compile preprocessFileLineNumbers "replay\magazine.sqf";
call compile preprocessFileLineNumbers "replay\firing.sqf";
call compile preprocessFileLineNumbers "replay\profiling.sqf";
call compile preprocessFileLineNumbers "replay\vehicle-motion.sqf";
call compile preprocessFileLineNumbers "replay\motion.sqf";
call compile preprocessFileLineNumbers "replay\lighting.sqf";
call compile preprocessFileLineNumbers "replay\portrait.sqf";
call compile preprocessFileLineNumbers "replay\team-lights.sqf";
call compile preprocessFileLineNumbers "replay\manual-camera.sqf";
call compile preprocessFileLineNumbers "replay\portrait-ui.sqf";
call compile preprocessFileLineNumbers "replay\aim.sqf";
call compile preprocessFileLineNumbers "replay\view-range.sqf";
call compile preprocessFileLineNumbers "replay\actors.sqf";
BRV4_fnc_renderActorsBase=BRP_fnc_renderActors;
BRP_fnc_renderActors={call BRV4_fnc_buildingFrame; call BRV4_fnc_renderActorsBase;};
call compile preprocessFileLineNumbers "replay\transitions.sqf";
call compile preprocessFileLineNumbers "replay\animation.sqf";
call compile preprocessFileLineNumbers "replay\powertrain.sqf";
// Fidelity sample gate. It is absent unless a probe copy states it, so a normal
// replay never compiles the recorder and pays none of its cost.
if (missionNamespace getVariable ["BRP_fidelity",false]) then {
    call compile preprocessFileLineNumbers "replay\fidelity.sqf";
};
call compile preprocessFileLineNumbers "replay\vehicle.sqf";
call compile preprocessFileLineNumbers "replay\config-effects.sqf";
call compile preprocessFileLineNumbers "replay\native-explosions.sqf";
call compile preprocessFileLineNumbers "replay\destruction.sqf";
call compile preprocessFileLineNumbers "replay\effects.sqf";
call compile preprocessFileLineNumbers "replay\sling.sqf";
call compile preprocessFileLineNumbers "replay\missiles.sqf";
call compile preprocessFileLineNumbers "replay\launcher-smoke.sqf";
call compile preprocessFileLineNumbers "replay\whizz.sqf";
call compile preprocessFileLineNumbers "replay\dust.sqf";
call compile preprocessFileLineNumbers "replay\pause.sqf";
call compile preprocessFileLineNumbers "replay\highlights.sqf";
call compile preprocessFileLineNumbers "replay\studio-layout.sqf";
call compile preprocessFileLineNumbers "replay\navigation.sqf";
call compile preprocessFileLineNumbers "replay\camera.sqf";
call compile preprocessFileLineNumbers "replay\hud.sqf";
call compile preprocessFileLineNumbers "replay\seek-state.sqf";
call compile preprocessFileLineNumbers "replay\player.sqf";
call compile preprocessFileLineNumbers "replay\pitch.sqf";
call compile preprocessFileLineNumbers "replay\stance-time.sqf"; call compile preprocessFileLineNumbers "replay\layer116.sqf";
call compile preprocessFileLineNumbers "replay\turret-pose.sqf";
call compile preprocessFileLineNumbers "replay\warmup.sqf";
// Read every page and prepare every chunk index before the first frame runs.
BRP_status="Reading replay";
call BRP_fnc_prebuildPages;
BRP_status="Preparing replay";
call BRP_fnc_prebuildChunks;
call BRP_fnc_warmPass;

{diag_log format ["Drewski Replay Mod: %1",_x];} forEach (BRP_manifest select 8);
[] spawn {
    while {BRP_running} do {
        private _ticket=[];
        // Atomically consume one request; a new UI tap cannot be cleared accidentally.
        isNil {
            if (BRP_seekRequest >= 0 && {diag_tickTime>=BRP_seekDeadline}) then {
                _ticket=[BRP_seekRequest,BRP_seekAdvance,BRP_seekGeneration];
                BRP_seekRequest=-1;
            };
        };
        if (_ticket isNotEqualTo []) then {_ticket call BRP_fnc_loadTime;};
        sleep 0.01;
    };
};
[] spawn {
    while {BRP_running} do {
        private _next=BRP_chunk+1;
        if (!BRP_loading && {BRP_seekRequest<0} && {_next < (BRP_manifest select 5)} && {_next!=BRP_prefetchFailed} && {BRP_prepared isEqualTo []}) then {
            try {
                private _loaded=[_next] call BRP_fnc_readChunk;
                if (BRP_chunk+1==_next && {BRP_seekRequest<0}) then {BRP_prepared=[_next,_loaded select 0,_loaded select 1,_loaded select 2];};
            } catch {BRP_prefetchFailed=_next; diag_log format ["Drewski Replay Mod prefetch: %1",_exception];};
        };
        sleep 0.2;
    };
};
BRP_lastFrame = diag_tickTime;
BRP_soundVolume=soundVolume; BRP_audioActive=true;
// Seconds a playback hold may last before it is ignored until the condition
// clears. A viewer who wants a longer hold has the replay's own pause, which is
// the space key or the HUD button, so the interrupt display needs no hold that
// can last for ever.
BRP_holdLimit=10;
BRP_holdFrom=-1; BRP_holdWhy=-1; BRP_holdLatched=false;
BRP_frameEH = addMissionEventHandler ["EachFrame", {
    private _frameStart=diag_tickTime;
    private _frameGap=diag_tickTime-BRP_lastFrame;
    private _dt = (diag_deltaTime max 0) min 0.1; BRP_lastFrame = _frameStart;
    if (!BRP_running) exitWith {};
    private _audio=call BRP_fnc_transportLive;
    if (_audio!=BRP_audioActive) then {0 fadeSound ([0, BRP_soundVolume] select (_audio)); BRP_audioActive=_audio;};
    // Playback holds its clock while the interrupt display is open or the client
    // has no focus, so a viewer who opens a menu gets a replay that waits. The
    // hold is bounded: a display nobody closes must not stop the replay for good,
    // and a run that stopped that way would leave no line saying why. Past the
    // limit the hold is ignored until the condition clears, and one line states
    // what held playback and for how long.
    private _hold = 0;
    if (!isNull findDisplay 49) then {_hold = 1;};
    if (_hold == 0 && {!isGameFocused}) then {_hold = 2;};
    private _holdOn = (_hold != 0) && {!(uiNamespace getVariable ["BR350_audit",false])};
    if (!_holdOn) then {BRP_holdFrom = -1; BRP_holdLatched = false;};
    if (_holdOn && {BRP_holdFrom < 0}) then {BRP_holdFrom = diag_tickTime; BRP_holdWhy = _hold;};
    if (_holdOn && {!BRP_holdLatched} && {(diag_tickTime - BRP_holdFrom) >= BRP_holdLimit}) then {
        BRP_holdLatched = true;
        diag_log format ["Drewski Replay Mod playback held %1 s by the %2, resumed",round (diag_tickTime - BRP_holdFrom),["","interrupt display","focus"] select BRP_holdWhy];
    };
    if (_holdOn && {!BRP_holdLatched}) exitWith {
        BRP_keys = createHashMap;
        call BRP_fnc_freezePowertrains;
    };
    if (_holdOn) then {BRP_keys = createHashMap;};
    if (!(call BRP_fnc_transportLive)) then {call BRP_fnc_freezePowertrains;} else {
        if (BRP_loading || {BRP_seekRequest>=0}) then {call BRP_fnc_holdPowertrains;};
    };

    if (!BRP_loading && {BRP_seekRequest < 0}) then {
        private _target=BRP_time;
        if (BRP_playing) then {
            private _advance=_dt*1000*BRP_rate + BRP_timeRemainder;
            _target=BRP_time+_advance;
            BRP_timeRemainder=_advance-(_target-BRP_time);
            _target=_target min BRP_duration;
        };
        if (floor (_target/BRP_interval) != BRP_chunk) then {[_target,true] call BRP_fnc_seek;} else {
            BRP_time = _target;
            private _eventStart=diag_tickTime;
            while {BRP_eventIndex < count BRP_events && {((BRP_events select BRP_eventIndex) select 1) <= BRP_time}} do {
                [BRP_events select BRP_eventIndex] call BRP_fnc_event; BRP_eventIndex = BRP_eventIndex + 1;
            };
            BRP_profileEvent=(diag_tickTime-_eventStart)*1000;
            private _renderStart=diag_tickTime;
            call BRP_fnc_renderActors;
            call BRP_fnc_holdPaused;
            if (diag_tickTime >= (missionNamespace getVariable ["BRP_nvgCheck",0])) then {
                BRP_nvgCheck=diag_tickTime+1;
                {private _o=_x select 2; if ((_o getVariable ["BRP_nvgPosition",-1])>=0) then {[_o] call BRP_fnc_syncNVG;};} forEach BR102_near;
                call BRP_fnc_uiFollowSafeZone;
            };
            BRP_profileRender=(diag_tickTime-_renderStart)*1000;
            private _fxStart=diag_tickTime;
            call BRP_fnc_queueEffects;
            BRP_pendingEffects=[];
            call BRP_fnc_nativeShotFrame;
            call BRP_fnc_effectFrame;
            call BRP_fnc_engineAudioFrame;
            BRP_profileEffects=(diag_tickTime-_fxStart)*1000;
            if (BRP_playing && {BRP_time >= BRP_duration}) then {[false] call BRP_fnc_pause; call BRP_fnc_poolClear;};
        };
    };
    [_dt] call BRP_fnc_cameraFrame;
    call BRP_fnc_lightFrame;
    if (DRL_on || {count DRL_rigs>0}) then {call DRL_fnc_frame};
    call BRP_fnc_hudFrame;
    [_frameStart,_frameGap] call BRP_fnc_profileFrame;
}];
BRP_drawEH = addMissionEventHandler ["Draw3D", {if (BRP_running && {!BRP_loading}) then {call BRP_fnc_drawHighlights;}; if (BRP_running && {!BRP_loading} && {count BRP_turretStreaks>0}) then {call BRP_fnc_drawTurretShots;}; if (BRP_running && {BRP_hud} && {!BRP_loading}) then {call BRP_fnc_labels;};}];
addMissionEventHandler ["Ended", {BRP_running=false; call BRP_fnc_poolClear; call DRL_fnc_clear; camUseNVG false; call BRP_fnc_clearEffects; call BRP_fnc_clearSling; 0 fadeSound BRP_soundVolume; BRP_camera cameraEffect ["TERMINATE","BACK"]; camDestroy BRP_camera;}];

