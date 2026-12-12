// Unattended replay probe. A normal replay never compiles this file: the gate
// is the mission variable BRP_probe, which defaults to false, and the only
// caller is the copy that a probe run builds.
//
// The report carries the evidence, one DRPROBE| line per mark, and the replay
// starts and ends itself, so a harness reads the report and no person touches
// the client. A replay that cannot reach its first frame, stops moving its
// clock, or outlives its own length is ended by the safety timer, so a stalled
// replay cannot hold the harness. A run may also start at a stated timecode:
// the seek is made once, after the first frame runs, and the marks and the
// clock are then weighed from that timecode.
if (!(missionNamespace getVariable ["BRP_probe",false])) exitWith {};
if (!isNil "BRP_probeOn") exitWith {};
BRP_probeOn=true;
BRP_probeStart=diag_tickTime;
BRP_probeReadyAt=0;
BRP_probeLast=BRP_probeStart;
BRP_probeGapMax=0;
BRP_probeReady=false;
BRP_probeStarted=false;
BRP_probeEnded=false;
BRP_probePlaying=false;
BRP_probeNext=1;
BRP_probeProgressAt=BRP_probeStart;
BRP_probeProgressTime=0;
// A run can start at a timecode instead of at zero: the harness states the
// millisecond it wants, and the seek is made once, on the frame after the
// replay's first frame runs, so the window under test begins there. The offset
// is the timecode playback starts its reference clock at.
BRP_probeSeekRequest=(missionNamespace getVariable ["BRP_probeSeek",-1]);
BRP_probeSeekAsked=false;
BRP_probeSeekLanded=BRP_probeSeekRequest<0;
BRP_probeSeekGen=-1;
// Counted from the probe's own start, so a seek that was never requested
// because the runtime states no seek interface still fails on its bound.
BRP_probeSeekAt=BRP_probeStart;
BRP_probeOffset=0;
// The bounds this run holds itself to, stated in the report before it runs:
// a replay that cannot reach its first frame, a clock that does not move, and
// a run that outlives its own length plus the slack. A seek has its own bound,
// because a seek that never lands is a run that never reaches its window.
// The load and slack bounds are provisional: the worst load a recorded report
// states is 106235 ms, measured from the probe compiling to the first frame,
// and the harness prints the launch-to-ready time of every run so these are
// set from measurement rather than from this guess.
BRP_probeLoadLimit=240;
BRP_probeStall=15;
BRP_probeSlack=120;
BRP_probeSeekLimit=45;
// A forced display. The harness states a replay time and how long the display
// stays open; the probe opens the interrupt display there and closes it itself.
// This is the only route that compiles: a statement smuggled through `--set`
// carries `NAME = VALUE;` and the engine rejects it at init.sqf.
BRP_probeOpenAt=missionNamespace getVariable ["BRP_probeOpenAt",-1];
BRP_probeOpenFor=missionNamespace getVariable ["BRP_probeOpenFor",10000];
BRP_probeOpened=false;
BRP_probeReleased=false;
BRP_probeOpenedAt=0;
BRP_probeHeld=0;
// A client that stays without focus ends the run as a control failure: the
// runtime holds its clock while the client has no focus, so the harness must
// not read that as a replay that cannot move.
BRP_probeControlLimit=60;

BRP_fnc_probeStep={
    params [["_name",""]];
    diag_log format ["DRPROBE|step|%1|%2|%3|%4",_name,round BRP_time,round diag_fps,round (BRP_probeGapMax*1000)];
    BRP_probeGapMax=0;
};

BRP_fnc_probeStop={
    params [["_reason",""]];
    if (BRP_probeEnded) exitWith {};
    BRP_probeEnded=true;
    diag_log format ["DRPROBE|stopping|%1|%2",_reason,round BRP_time];
    // END1 is the ending an autotest mission states. A mission that defines no
    // such ending ignores it, so forceEnd releases the client either way.
    [] spawn {
        sleep 0.5;
        endMission "END1";
        sleep 5;
        diag_log "DRPROBE|forceend";
        forceEnd;
    };
};

BRP_fnc_probeEnd={
    if (BRP_probeEnded) exitWith {};
    // The generation the window was opened on and the generation the runtime
    // ended on travel with the end, so a seek that a later request superseded
    // during the window cannot pass silently.
    diag_log format ["DRPROBE|end|%1|duration|%2|%3",round BRP_time,
        missionNamespace getVariable ["BRP_seekGeneration",-1],BRP_probeSeekGen];
    ["duration"] call BRP_fnc_probeStop;
};

BRP_fnc_probeSafety={
    params [["_reason",""]];
    if (BRP_probeEnded) exitWith {};
    diag_log format ["DRPROBE|safety|%1|%2",_reason,round BRP_time];
    [_reason] call BRP_fnc_probeStop;
};

diag_log format ["DRPROBE|limit|%1|%2|%3|%4|%5",BRP_probeLoadLimit,BRP_probeStall,BRP_probeSlack,BRP_probeControlLimit,BRP_probeSeekLimit];

// One frame of the probe. It is stated as a named function so the headless
// bootstrap can call it from its clock loop, where no EachFrame handler runs.
BRP_fnc_probeFrame={
    if (!BRP_probeOn || {BRP_probeEnded}) exitWith {};
    // A dedicated server has no window to focus, so the focus control is not a
    // state it can fail: it reads as focused there. A client reads the truth.
    private _focused=if (missionNamespace getVariable ["BRP_headless",false]) then {true} else {isGameFocused};
    private _now=diag_tickTime;
    private _gap=_now-BRP_probeLast;
    BRP_probeLast=_now;
    if (!BRP_probeReady) then {
        if (_now-BRP_probeStart>BRP_probeLoadLimit) exitWith {["load"] call BRP_fnc_probeSafety;};
        if (!isNil "BRP_fnc_pause" && {!isNil "BRP_playing"}) then {
            // A replay holds its first frame until a viewer plays it, so the
            // probe plays it: the same call the space key and the play button
            // make. It is made once, and the ready mark states when the first
            // frame ran.
            if (!BRP_probeStarted) then {
                BRP_probeStarted=true;
                // The replay's bootstrap is spawned and states its own defaults
                // after init.sqf ends, so the pairs init.sqf wrote are applied
                // once more here, after the bootstrap has run and before the
                // first frame plays.
                {missionNamespace setVariable [_x select 0, call compile (_x select 1)];} forEach (missionNamespace getVariable ["BRP_probeSettings",[]]);
                if (!BRP_playing) then {[true] call BRP_fnc_pause;};
            };
            if (!isNil "BRP_time" && {BRP_time>0}) then {
                BRP_probeReady=true;
                BRP_probeReadyAt=_now;
                BRP_probeProgressAt=_now;
                BRP_probeProgressTime=BRP_time;
                BRP_probePlaying=BRP_playing;
                BRP_probeFocused=_focused;
                BRP_probeFocusAt=_now;
                diag_log format ["DRPROBE|ready|%1|%2|%3|%4",round ((_now-BRP_probeStart)*1000),round BRP_duration,count BRP_actors,count BRV4_objects];
                // A run that starts at a timecode seeks once, here, before the
                // first mark: the window under test begins at that timecode.
                // The request and the generation it opened are both logged, so
                // a later request that superseded it is visible in the report.
                if (BRP_probeSeekRequest>0 && {!BRP_probeSeekAsked} && {!isNil "BRP_fnc_seek"} && {!isNil "BRP_seekGeneration"}) then {
                    BRP_probeSeekAsked=true;
                    BRP_probeSeekAt=_now;
                    [BRP_probeSeekRequest] call BRP_fnc_seek;
                    BRP_probeSeekGen=BRP_seekGeneration;
                    diag_log format ["DRPROBE|seek|%1|%2",BRP_probeSeekRequest,BRP_probeSeekGen];
                };
                // Every stated setting a run names is at its first frame, so a
                // run that turned one off proves it: the bootstrap states its own
                // defaults after the first lines of init.sqf have run.
                diag_log format ["DREWSKI_PROBE_STATE|hud=%1|pool=%2",BRP_hud,missionNamespace getVariable ["BRP_pool",true]];
            };
        };
    } else {
        // Until the seek lands the window has not started, so nothing in it is
        // weighed: the load the seek pays is its own cost, and the seek has its
        // own bound because one that never lands never reaches its window. The
        // frame the seek landed on paid the seek, so it is not a frame gap.
        private _fresh=false;
        if (!BRP_probeSeekLanded) then {
            if (BRP_seekTarget<0 && {BRP_seekGeneration==BRP_probeSeekGen} && {(abs (BRP_time-BRP_probeSeekRequest))<2000}) then {
                BRP_probeSeekLanded=true;
                BRP_probeOffset=BRP_time;
                BRP_probeReadyAt=_now;
                BRP_probeProgressAt=_now;
                BRP_probeProgressTime=BRP_time;
                BRP_probeGapMax=0;
                BRP_probeNext=1;
                BRP_probePlaying=BRP_playing;
                BRP_probeFocused=_focused;
                BRP_probeFocusAt=_now;
                _fresh=true;
                diag_log format ["DRPROBE|seeked|%1|%2",round BRP_time,BRP_probeSeekGen];
            } else {
                if (_now-BRP_probeSeekAt>BRP_probeSeekLimit) then {
                    diag_log format ["DRPROBE|state|focus=%1|playing=%2|loading=%3|t=%4",
                        [0,1] select _focused,[0,1] select BRP_playing,[0,1] select BRP_loading,round BRP_time];
                    ["seek"] call BRP_fnc_probeSafety;
                };
            };
        };
        // The window is weighed from the timecode it started at. Its first
        // frame is still the seek's frame, so that one is not weighed either.
        // A forced display, so a run can meet the hold by design instead of by
        // accident. It is off unless the harness states a replay time. The
        // release mark is written before the display closes, so the clock it
        // states shows whether playback resumed while the display was still up.
        if (BRP_probeOpenAt>=0 && {!BRP_probeOpened} && {BRP_time>=BRP_probeOpenAt}) then {
            BRP_probeOpened=true;
            BRP_probeOpenedAt=BRP_time;
            BRP_probeHeld=diag_tickTime;
            // `createDialog` is the unary call that makes the display from its
            // config, so its id is the one in the config: RscDisplayInterrupt is
            // 49, which is the condition the runtime's hold tests. `createDisplay`
            // is binary and makes a child with a new id, so it leaves 49 null.
            createDialog "RscDisplayInterrupt";
            private _probeId=findDisplay 49;
            private _probeNull=if (isNull _probeId) then {1} else {0};
            private _probeIdd=if (_probeNull==0) then {ctrlIDD _probeId} else {-1};
            diag_log format ["DRPROBE|display|%1|%2",_probeNull,_probeIdd];
            diag_log format ["DRPROBE|forced|%1|%2",round BRP_time,round ((diag_tickTime-BRP_probeStart)*1000)];
        };
        if (BRP_probeOpened && {!BRP_probeReleased} && {(diag_tickTime-BRP_probeHeld)*1000>=BRP_probeOpenFor}) then {
            BRP_probeReleased=true;
            diag_log format ["DRPROBE|released|%1|%2",round BRP_time,round ((diag_tickTime-BRP_probeStart)*1000)];
            if (!isNull findDisplay 49) then {(findDisplay 49) closeDisplay 0;};
        };
        if (BRP_probeSeekLanded && {!_fresh}) then {
            if (_now-BRP_probeReadyAt>BRP_probeSlack+((BRP_duration-BRP_probeOffset)/1000)) exitWith {["run"] call BRP_fnc_probeSafety;};
            if (_focused != BRP_probeFocused) then {
                BRP_probeFocused=_focused;
                BRP_probeFocusAt=_now;
                diag_log format ["DRPROBE|focus|%1|%2",[0,1] select BRP_probeFocused,round BRP_time];
            };
            if (BRP_playing && {_focused}) then {BRP_probeGapMax=BRP_probeGapMax max _gap;};
            // A backward jump is a seek, not a stall: the clock moved, so
            // nothing is stuck, and a person may jump back at any time. The
            // baseline moves to the new time and the deadline to now, and the
            // jump is logged once so the report shows why the run did not stall.
            // A clock that stops without a jump still runs into the stall below.
            if (BRP_time<BRP_probeProgressTime) then {
                diag_log format ["DRPROBE|seek|%1|%2|back",round BRP_probeProgressTime,round BRP_time];
                BRP_probeProgressTime=BRP_time;
                BRP_probeProgressAt=_now;
            };
            if (BRP_time>BRP_probeProgressTime+500) then {BRP_probeProgressAt=_now;BRP_probeProgressTime=BRP_time;};
            // A client without focus holds the runtime's clock, so that time is not
            // a stall and is not weighed. Time held without focus is a control
            // failure once it passes the stated limit.
            if (!_focused) then {BRP_probeProgressAt=_now;};
            if (!_focused && {_now-BRP_probeFocusAt>BRP_probeControlLimit}) exitWith {
                diag_log format ["DRPROBE|state|focus=0|playing=%1|loading=%2|t=%3",
                    [0,1] select BRP_playing,[0,1] select BRP_loading,round BRP_time];
                ["control"] call BRP_fnc_probeSafety;
            };
            if (BRP_playing && {_focused} && {_now-BRP_probeProgressAt>BRP_probeStall}) exitWith {
                diag_log format ["DRPROBE|state|focus=%1|playing=%2|loading=%3|t=%4",
                    [0,1] select _focused,[0,1] select BRP_playing,[0,1] select BRP_loading,round BRP_time];
                ["stall"] call BRP_fnc_probeSafety;
            };
            if (BRP_time>=BRP_duration) exitWith {call BRP_fnc_probeEnd;};
            while {!BRP_probeEnded && {BRP_time>=(BRP_probeOffset+(BRP_probeNext*1000))}} do {
                [format ["t%1",BRP_probeNext]] call BRP_fnc_probeStep;
                BRP_probeNext=BRP_probeNext+(if (BRP_probeNext==1) then {4} else {5});
            };
        };
    };
    if (BRP_probeReady && {BRP_probeSeekLanded} && {BRP_playing!=BRP_probePlaying}) then {
        BRP_probePlaying=BRP_playing;
        [if (BRP_playing) then {"resume"} else {"pause"}] call BRP_fnc_probeStep;
    };
};
BRP_probeFrameEH = addMissionEventHandler ["EachFrame",{call BRP_fnc_probeFrame;}];
