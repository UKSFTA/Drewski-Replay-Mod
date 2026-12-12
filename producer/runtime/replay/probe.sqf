// Unattended replay probe. A normal replay never compiles this file: the gate
// is the mission variable BRP_probe, which defaults to false, and the only
// caller is the copy that a probe run builds.
//
// The report carries the evidence, one DRPROBE| line per mark, and the replay
// starts and ends itself, so a harness reads the report and no person touches
// the client. A replay that cannot reach its first frame, stops moving its
// clock, or outlives its own length is ended by the safety timer, so a stalled
// replay cannot hold the harness.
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
// The bounds this run holds itself to, stated in the report before it runs:
// a replay that cannot reach its first frame, a clock that does not move, and
// a run that outlives its own length plus the slack.
BRP_probeLoadLimit=240;
BRP_probeStall=15;
BRP_probeSlack=120;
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
    diag_log format ["DRPROBE|end|%1|duration",round BRP_time];
    ["duration"] call BRP_fnc_probeStop;
};

BRP_fnc_probeSafety={
    params [["_reason",""]];
    if (BRP_probeEnded) exitWith {};
    diag_log format ["DRPROBE|safety|%1|%2",_reason,round BRP_time];
    [_reason] call BRP_fnc_probeStop;
};

diag_log format ["DRPROBE|limit|%1|%2|%3|%4",BRP_probeLoadLimit,BRP_probeStall,BRP_probeSlack,BRP_probeControlLimit];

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
                // The gates a run states as they are at the first frame, so a run
                // that turned one off proves it: the bootstrap states its own
                // defaults after the first lines of init.sqf have run.
                diag_log format ["DREWSKI_PROBE_STATE|hud=%1|pool=%2",BRP_hud,missionNamespace getVariable ["BRP_pool",true]];
            };
        };
    } else {
        if (_now-BRP_probeReadyAt>BRP_probeSlack+(BRP_duration/1000)) exitWith {["run"] call BRP_fnc_probeSafety;};
        if (_focused != BRP_probeFocused) then {
            BRP_probeFocused=_focused;
            BRP_probeFocusAt=_now;
            diag_log format ["DRPROBE|focus|%1|%2",[0,1] select BRP_probeFocused,round BRP_time];
        };
        if (BRP_playing && {_focused}) then {BRP_probeGapMax=BRP_probeGapMax max _gap;};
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
        while {!BRP_probeEnded && {BRP_time>=(BRP_probeNext*1000)}} do {
            [format ["t%1",BRP_probeNext]] call BRP_fnc_probeStep;
            BRP_probeNext=BRP_probeNext+(if (BRP_probeNext==1) then {4} else {5});
        };
    };
    if (BRP_probeReady && {BRP_playing!=BRP_probePlaying}) then {
        BRP_probePlaying=BRP_playing;
        [if (BRP_playing) then {"resume"} else {"pause"}] call BRP_fnc_probeStep;
    };
};
BRP_probeFrameEH = addMissionEventHandler ["EachFrame",{call BRP_fnc_probeFrame;}];
