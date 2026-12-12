// Headless playback bootstrap. A dedicated server reaches this file from
// init.sqf in place of the viewer bootstrap. It compiles the playback machinery
// and keeps the applied state identical to a client run, but it drives the
// replay clock from a scheduler, because a server has no render loop.
//
// Only what applies state is compiled. A presentation file is skipped and the
// reason is stated on its line, so the omission is deliberate and visible.
if (!(missionNamespace getVariable ["BRP_headless",isDedicated])) exitWith {};
if (!isDedicated) exitWith {};

call compile preprocessFileLineNumbers "replay\read117.sqf";
call compile preprocessFileLineNumbers "replay\cue-tracks.sqf";
BRP_manifest = parseSimpleArray loadFile "replay\manifest.sqf";
if (!(count BRP_manifest in [10,11,12]) || {(BRP_manifest select 0) != 1} || {toLower (BRP_manifest select 1) != toLower worldName}) exitWith {
    diag_log "DRHEADLESS|abort|missing or unsupported replay data";
};

BRV4_objects=[];
if (fileExists "replay\mission-objects.sqf") then {
    private _rows = parseSimpleArray (["mission-objects.sqf"] call BR116_fnc_readPage);
    {
        _x params ["_class","_model","_simple","_pos","_dir","_up","_scale"];
        private _o = objNull;
        if (_class == "#hiddenTerrain") then {
            private _match = objNull;
            private _best = 0.25;
            {
                if (toLower ((getModelInfo _x) param [1,""]) == toLower _model) then {
                    private _distance = (getPosWorld _x) vectorDistance _pos;
                    if (_distance <= _best) then {_best = _distance; _match = _x;};
                };
            } forEach (nearestTerrainObjects [_pos,[],5,false,true]);
            if (!isNull _match) then {_match hideObject true;};
        } else {
            if (!_simple && {isClass (configFile >> "CfgVehicles" >> _class)}) then {
                _o = createVehicleLocal [_class,[0,0,0],[],0,"CAN_COLLIDE"];
            };
            if (isNull _o && {_model != ""}) then {_o = createSimpleObject [_model,_pos,true];};
            if (!isNull _o) then {
                _o enableSimulation false;
                _o allowDamage false;
                _o setObjectScale _scale;
                _o setVectorDirAndUp [_dir,_up];
                _o setPosWorld _pos;
                BRV4_objects pushBack _o;
            };
        };
    } forEach _rows;
    diag_log format ["DRHEADLESS|objects|%1",count BRV4_objects];
};

BRP_positionReference=BRP_manifest param [10,"ASL"];
if (!(BRP_positionReference in ["ASL","ATL"])) exitWith {diag_log "DRHEADLESS|abort|position reference";};
BRP_fnc_worldPosition={params ["_p"]; if (BRP_positionReference=="ATL") then {ATLToASL _p} else {+_p}};
BRP_duration = BRP_manifest select 3;
BRP_interval = BRP_manifest select 4;
BRP_origin = [BRP_manifest select 7] call BRP_fnc_worldPosition;

// State pair for every variable the shared machinery reads. It is the same set
// the viewer bootstrap states, minus the camera, HUD and selection fields.
BRD_on=false; BRS_on=false; BRS_actor=-1; BRS_partner=-1; DRC_subject=-1; BRP_navSelected=-1;
BRP_time = 0; BRP_rates=[0.1,0.25,0.5,1,2,4]; BRP_rate = 1; BRP_timeRemainder=0;
BRP_playing = false; BRP_loading = true; BRP_running = true;
BRP_hud = false; BRP_cursor = false;
// Camera fields the shared range code reads. There is no camera, so the values
// are the viewer's defaults. BRP_camera is one invisible object at the replay
// origin: the effect and dust filters read a position from it, so it must be a
// real object and not a null one.
BRP_fov=0.75; BRP_fovTarget=0.75; BRP_yaw=0; BRP_pitch=-25; BRP_yawTarget=0; BRP_pitchTarget=-25;
BRP_camera=createVehicleLocal ["Land_HelipadEmpty_F",[0,0,0],[],0,"CAN_COLLIDE"];
BRP_camera enableSimulation false; BRP_camera hideObject true;
BRP_camera setPosASL BRP_origin;
BRD_subject=-1; BRP_selected = -1; BRP_follow = -1;
// Lighting and tracer switches the shared files read. Nothing is lit and
// nothing is drawn, so the values state "off" rather than a default.
BRP_bulletLines=false; BRP_lightDate=[]; BRP_lightOverride=false;
// The weather override is the viewer's own weather choice, stated in the
// skipped lighting.sqf. The shared environment path reads it every apply, so
// the empty list is restated here: an undefined read aborts the apply.
BR91_weatherOverride=[];
// BRP_bakeGroups is not restated: the export writes it into the mission's
// init.sqf before this file runs, and a guessed count would read the wrong
// moves page. The static check reads only the runtime, so it does not weigh it.
BRP_context = createHashMap; BRP_actors = createHashMap; BRP_tracks = createHashMap; BRP_payloads = createHashMap;
BR89_patrol=[]; BR89_helis=[]; BR89_floods=[]; BR89_startedRigs=createHashMap;
BRP_missing = []; BRP_events = []; BRP_eventIndex = 0; BRP_chunk = -1; BRP_seekRequest = 0;
BRP_seekAdvance = false; BRP_streaming=false;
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

// Playback machinery. The order follows the viewer bootstrap so a function is
// defined before the file after it can call it at load.
call compile preprocessFileLineNumbers "replay\building-states-runtime.sqf";
call compile preprocessFileLineNumbers "replay\magazine.sqf";
call compile preprocessFileLineNumbers "replay\firing.sqf";
call compile preprocessFileLineNumbers "replay\profiling.sqf";
call compile preprocessFileLineNumbers "replay\vehicle-motion.sqf";
call compile preprocessFileLineNumbers "replay\motion.sqf";
call compile preprocessFileLineNumbers "replay\aim.sqf";
call compile preprocessFileLineNumbers "replay\actors.sqf";
// The raw renderer applies actor transforms only. The viewer wraps it so the
// recorded building states advance first, and the same wrapper is stated here:
// a building frame that never runs is a state gap, not a cosmetic one.
BRV4_fnc_renderActorsBase=BRP_fnc_renderActors;
BRP_fnc_renderActors={call BRV4_fnc_buildingFrame; call BRV4_fnc_renderActorsBase;};
call compile preprocessFileLineNumbers "replay\transitions.sqf";
call compile preprocessFileLineNumbers "replay\animation.sqf";
call compile preprocessFileLineNumbers "replay\powertrain.sqf";
call compile preprocessFileLineNumbers "replay\vehicle.sqf";
call compile preprocessFileLineNumbers "replay\config-effects.sqf";
call compile preprocessFileLineNumbers "replay\native-explosions.sqf";
call compile preprocessFileLineNumbers "replay\destruction.sqf";
call compile preprocessFileLineNumbers "replay\effects.sqf";
call compile preprocessFileLineNumbers "replay\sling.sqf";
call compile preprocessFileLineNumbers "replay\missiles.sqf";
call compile preprocessFileLineNumbers "replay\launcher-smoke.sqf";
call compile preprocessFileLineNumbers "replay\dust.sqf";
call compile preprocessFileLineNumbers "replay\pause.sqf";
call compile preprocessFileLineNumbers "replay\seek-state.sqf";
call compile preprocessFileLineNumbers "replay\player.sqf";
call compile preprocessFileLineNumbers "replay\view-range.sqf";
call compile preprocessFileLineNumbers "replay\stance-time.sqf";
call compile preprocessFileLineNumbers "replay\layer116.sqf";
call compile preprocessFileLineNumbers "replay\turret-pose.sqf";
call compile preprocessFileLineNumbers "replay\warmup.sqf";

// Skipped, each for one reason:
// camera.sqf           a camera needs a renderer and a display.
// hud.sqf              display controls and key hints, and none are drawn.
// portrait.sqf, portrait-ui.sqf  head textures and UI, drawn only on a client.
// manual-camera.sqf    mouse input, and the server has no mouse.
// navigation.sqf       key handlers, and the server has no keyboard.
// studio-layout.sqf    camera rigs and lighting placement, drawn only.
// highlights.sqf, lighting.sqf  Draw3D marks and UI date fields.
// audio.sqf, speech.sqf, whizz.sqf  an audio device, and none is present.
// team-lights.sqf, lamp-*.sqf  placed lights, and nothing is lit.
// view-range.sqf is compiled: it also builds the near-actor list effects read.
// The names shared code calls are stubbed, so a skipped path stays closed
// instead of raising an undefined-variable error mid-run.
BRP_fnc_speechStop={};
BRP_fnc_speech={};
BRP_fnc_engineAudioFrame={};
BRP_fnc_stopEngineAudio={};
BRP_fnc_whizzFrame={};
BRP_fnc_clearWhizz={};
// An engine voice needs an audio device. The state that reaches the actor is
// unaffected: prepareEngineAudio only opens the source that stopEngineAudio
// closes, so an empty pair leaves the recorded powertrain applied.
BRP_fnc_prepareEngineAudio={};
// A recorded sound event resolves to a sample path. No device plays it, so the
// path is empty and the caller skips the sound instead of loading it.
BRP_fnc_audioFile={""};
// A lamp rig is a placed light. The rig is marked started so the actor loop
// stops asking, and no light is created.
BR89_fnc_startLampRig={params ["_name"]; BR89_startedRigs set [_name,true];};
// The director camera is a client view. BRD_on is false here, so the call is
// unreachable, and an empty body keeps the name closed on the branch.
BRD_fnc_reset={};

if (missionNamespace getVariable ["BRP_fidelity",false]) then {
    call compile preprocessFileLineNumbers "replay\fidelity.sqf";
    // A server fires EachFrame too. The clock loop calls the frame, so the
    // handler is removed: two drivers would count one frame twice.
    removeMissionEventHandler ["EachFrame",BRP_fidelityEH];
};

BRP_status="Reading replay";
call BRP_fnc_prebuildPages;
BRP_status="Preparing replay";
call BRP_fnc_prebuildChunks;
call BRP_fnc_warmPass;

{diag_log format ["Drewski Replay Mod: %1",_x];} forEach (BRP_manifest select 8);

// Chunk prefetch, as in the viewer bootstrap: the next chunk index is prepared
// while the current one plays, so a chunk edge costs no read.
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

// The clock. A dedicated server has no render loop, so a scheduler loop reads
// diag_tickTime and advances BRP_time by the measured elapsed time, at the rate
// the replay states. The loop polls every BRP_headlessInterval seconds.
//
// 0.05 s is chosen: the runtime clamps one step to 0.1 s, so twice the polling
// interval is the largest step the viewer ever applies, and a chunk edge and an
// event list are applied by replay time rather than by frame, so a coarser step
// changes when state is observed and not what state is applied. The loop sets
// no waitUntil and sleeps on every pass, so the engine scheduler and the
// server's network thread run between passes; a step that overruns is clamped,
// never a busy wait.
BRP_headlessInterval=0.05;
BRP_lastFrame=diag_tickTime;
BRP_headlessFrame={
    private _frameStart=diag_tickTime;
    private _dt=_frameStart-BRP_lastFrame;
    if (_dt<0) then {_dt=0};
    _dt=_dt min 0.1;
    BRP_lastFrame=_frameStart;
    if (!BRP_running) exitWith {};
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
            while {BRP_eventIndex < count BRP_events && {((BRP_events select BRP_eventIndex) select 1) <= BRP_time}} do {
                [BRP_events select BRP_eventIndex] call BRP_fnc_event; BRP_eventIndex = BRP_eventIndex + 1;
            };
            call BRP_fnc_renderActors;
            call BRP_fnc_queueEffects;
            BRP_pendingEffects=[];
            call BRP_fnc_nativeShotFrame;
            call BRP_fnc_effectFrame;
            if (BRP_playing && {BRP_time >= BRP_duration}) then {[false] call BRP_fnc_pause; call BRP_fnc_poolClear;};
        };
    };
    if (!isNil "BRP_fnc_probeFrame") then {call BRP_fnc_probeFrame;};
    if (!isNil "BRP_fnc_fidelityFrame") then {call BRP_fnc_fidelityFrame;};
    // The viewer emits the pose counters from its display frame. A server has
    // no display frame, so the same line is emitted here at the same cadence:
    // it is the only way a headless run states which clock drove the bodies.
    if (diag_tickTime>=BRP_poseNext) then {BRP_poseNext=diag_tickTime+5; call BRP_fnc_profileAnimation;};
};

[] spawn {
    // The seek ticket consumer, as in the viewer bootstrap, but this file owns
    // none: the probe drives the only seek, and it is the initial play.
    while {BRP_running} do {
        private _ticket=[];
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

if (missionNamespace getVariable ["BRP_probe",false]) then {
    call compile preprocessFileLineNumbers "replay\probe.sqf";
    removeMissionEventHandler ["EachFrame",BRP_probeFrameEH];
};

[] spawn {
    while {BRP_running} do {
        call BRP_headlessFrame;
        sleep BRP_headlessInterval;
    };
};

diag_log format ["DRHEADLESS|bootstrap|interval=%1|duration=%2|chunks=%3",BRP_headlessInterval,BRP_duration,BRP_manifest select 5];
