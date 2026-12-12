// One pause path for the space key, the HUD play or pause button and the end of
// playback. Nothing else sets BRP_playing.
//
// Single player freezes simulation and game time with setAccTime 0 and releases
// it with setAccTime 1. setAccTime is disabled in multiplayer, so there the
// fallback deletes live particle sources, transient effect objects and every
// tracked sound. Actors, vehicles and the camera stay. Effects deleted by the
// fallback are not rebuilt on resume: the next recorded effect event is the
// first one that plays.
//
// Expiry lists stay in diag_tickTime. On resume each stored expiry moves
// forward by the pause duration, so a paused effect does not expire at once.
// Missile objects carry no expiry: their position comes from BRP_time.
// The freeze stops mission time as well, so a seek started while paused waits
// on diag_tickTime and finishes when playback resumes.
BRP_pauseAt=0;

BRP_fnc_pauseClearEffects={
    {deleteVehicle (_x select 0);} forEach BRP_nativeBlasts; BRP_nativeBlasts=[];
    {deleteVehicle _y;} forEach BRP_fxObjects; BRP_fxObjects=createHashMap;
    {deleteVehicle (_x select 0);} forEach BRP_fxTransient; BRP_fxTransient=[];
    call BRP_fnc_clearMissiles;
    // Launcher smoke lives in BRP_fxTransient; its expiry list only gates new puffs.
    BRP_lsActive=[];
    call BRP_fnc_clearDust;
    {stopSound (_x select 0);} forEach BRP_fxSounds; BRP_fxSounds=[];
    call BRP_fnc_speechStop;
};

BRP_fnc_pauseShiftExpiry={
    private _span=diag_tickTime-BRP_pauseAt;
    if (_span<=0) exitWith {};
    {_x set [1,(_x select 1)+_span];} forEach BRP_fxTransient;
    {_x set [1,(_x select 1)+_span];} forEach BRP_fxSounds;
    {_x set [1,(_x select 1)+_span];} forEach BRP_nativeBlasts;
    {_x set [1,(_x select 1)+_span];} forEach BRP_dustSources;
    BRP_lsActive=BRP_lsActive apply {_x+_span};
};

// The paused badge is stated where the pause is decided, so a run without a
// display still defines it and the call is closed rather than undefined.
BRP_fnc_pausedState = {
    private _overlay=uiNamespace getVariable ["BRP_overlay",displayNull];
    if (isNull _overlay) exitWith {};
    private _badge=_overlay displayCtrl 121;
    if (isNull _badge) exitWith {};
    _badge ctrlShow (!BRP_playing && {!BRP_cursor});
};
// A replay that starts paused never crosses the pause transition, so the engine
// kept simulating water and waves under a frozen clock. The freeze is applied
// once, when the first frame is up and the replay is not playing.
BRP_fnc_holdPaused = {
    if (BRP_playing || {BRP_loading}) exitWith {};
    if (!isNil "BRP_pausedApplied") exitWith {};
    BRP_pausedApplied=true;
    if (isMultiplayer) then {call BRP_fnc_pauseClearEffects;} else {setAccTime 0;};
};
BRP_fnc_pause={
    // false pauses, true resumes. The status text goes up before any freeze so
    // it is on screen when frames stop.
    params [["_playing",!BRP_playing,[true]],["_status","",[""]]];
    if (_status!="") then {BRP_status=_status; hintSilent _status;};
    if (_playing isEqualTo BRP_playing) exitWith {};
    BRP_playing=_playing;
    call BRP_fnc_pausedState;
    if (_playing) exitWith {
        BRP_pausedApplied=nil;
        if (!isMultiplayer) then {setAccTime 1;};
        call BRP_fnc_pauseShiftExpiry;
        // Reset after the freeze lifts so the replay clock does not jump.
        BRP_lastFrame=diag_tickTime;
    };
    BRP_pauseAt=diag_tickTime;
    0 fadeSound 0; BRP_audioActive=false;
    {[_y] call BRP_fnc_stopEngineAudio;} forEach BRP_actors;
    // A paused replay holds no speech; the next line starts on resume.
    call BRP_fnc_speechStop;
    if (isMultiplayer) then {call BRP_fnc_pauseClearEffects;} else {setAccTime 0;};
};
