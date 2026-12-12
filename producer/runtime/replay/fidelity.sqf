// Gated fidelity recorder. A normal replay never compiles this file: the gate is
// the mission variable BRP_fidelity, which is absent by default, and the only
// caller is the bootstrap line that reads it.
//
// One compact line per sampled actor states what playback produced, and what the
// recording asked for. validation/fidelity-diff.cjs reads those lines beside the
// decoded recording, so a playback test can prove a match with numbers instead of
// a screenshot.
//
// The line is `FID|<t>|<id>|<px>,<py>,<pz>|<stance>|<anim>|<life>|<yaw>,<pitch>|<wantStance>|<wantAnim>|<wantLife>`.
// Position is centimetres and ASL, so it is short and compares with the recorded
// world position without a unit conversion. Angles are whole degrees. The first
// seven fields are the engine's state; the last three are the recorded state the
// runtime decoded, so the diff weighs the engine against the recording.
if (isNil "BRP_fidelityOn") then {
    BRP_fidelityOn = true;
    // Rate cap. One replay second takes BRP_fidelityPerTick actors from a
    // rotating offset, so the log never takes more than perTick lines a second.
    // At 50 actors that is 5 lines a second. A chunk edge adds one sweep of up
    // to BRP_fidelitySweep actors, because a chunk edge is where the recording
    // places one motion sample an actor.
    BRP_fidelityPerTick = 5;
    BRP_fidelitySweep = 50;
    BRP_fidelityLines = 0;
    BRP_fidelitySkipped = 0;
    BRP_fidelityStart = diag_tickTime;
    diag_log format ["FID|limit|interval=1|perTick=%1|sweep=%2|linesPerSecond=%1", BRP_fidelityPerTick, BRP_fidelitySweep];
};

// The stance is the engine's own word, shortened to its first letter. The
// recorded stance comes from the recorded clip name, so it exists even when the
// engine reports UNDEFINED.
BRP_fnc_fidelityStance = {
    params ["_clip"];
    private _lower = toLower _clip;
    if ("pknl" in _lower) exitWith {"C"};
    if ("ppne" in _lower) exitWith {"P"};
    if ("perc" in _lower) exitWith {"S"};
    "-"
};

BRP_fnc_fidelityLife = {
    params ["_o"];
    if (_o getVariable ["BRP_dead",false]) exitWith {"D"};
    if (_o getVariable ["BRV42_down",false]) exitWith {"U"};
    "A"
};

BRP_fnc_fidelityEngineLife = {
    params ["_o"];
    private _state = toUpper lifeState _o;
    if (_state == "DEAD") exitWith {"D"};
    if (_state in ["INJURED","UNCONSCIOUS","INCAPACITATED"]) exitWith {"U"};
    "A"
};

BRP_fnc_fidelityShort = {
    params ["_text",["_limit",20]];
    private _out = toLower _text;
    if (count _out > _limit) then {_out = _out select [0,_limit]};
    _out
};

// A sample is valid only when the runtime is driving this very object. A
// range-culled puppet sleeps, and a sleeping body keeps the head and the pose
// where they stopped, so a row taken from one would report a fidelity error that
// is a measurement error. Such rows are counted and left out.
BRP_fnc_fidelitySampled = {
    params ["_id"];
    private _o = BRP_actors getOrDefault [_id,objNull];
    if (isNull _o) exitWith {false};
    if ((BRP_actors get _id) isNotEqualTo _o) exitWith {false};
    if ((_o getVariable ["BRP_id",-1]) != _id) exitWith {false};
    simulationEnabled _o
};

// One line an actor.
BRP_fnc_fidelityLine = {
    params ["_id"];
    if (!([_id] call BRP_fnc_fidelitySampled)) exitWith {BRP_fidelitySkipped = BRP_fidelitySkipped + 1;};
    private _o = BRP_actors get _id;
    private _pos = getPosASL _o;
    // The engine's `stance` reads UNDEFINED for a body whose move is driven by a
    // switchMove phase, so the posture is read from the animation the engine is
    // actually in. That is the same scale the recording states.
    private _engineAnim = animationState _o;
    private _stance = [_engineAnim] call BRP_fnc_fidelityStance;
    private _life = [_o] call BRP_fnc_fidelityEngineLife;
    private _eye = eyeDirection _o;
    private _yaw = round ((_eye select 0) atan2 (_eye select 1));
    private _pitch = round (asin ((_eye select 2) max -1 min 1));
    private _wantAnim = _o getVariable ["BRP_animation",""];
    private _wantStance = if (_wantAnim == "") then {"-"} else {[_wantAnim] call BRP_fnc_fidelityStance};
    private _wantLife = [_o] call BRP_fnc_fidelityLife;
    // Seven placeholders at most: `format` is stated for %1 to %9, so a line
    // longer than nine fields is joined from parts rather than trusted to %10.
    // `str` is used for the centimetres because `format` states a number past a
    // million in exponent form, which would lose the centimetre.
    // The sample time is the replay second the sample belongs to, not the frame
    // it happened to be taken on. A frame lands wherever the host gets to it, so
    // the observed time differs between two runs of one replay; the scheduled
    // time does not, which is what lets two runs be compared exactly.
    private _line = format ["FID|%1|%2|%3|%4|%5|%6|%7",
        str (1000 * floor (BRP_time / 1000)),
        str _id,
        (str (round ((_pos select 0) * 100))) + "," + (str (round ((_pos select 1) * 100))) + "," + (str (round ((_pos select 2) * 100))),
        _stance,
        [_engineAnim] call BRP_fnc_fidelityShort,
        _life,
        (str _yaw) + "," + (str _pitch)];
    diag_log (_line + "|" + _wantStance + "|" + ([_wantAnim] call BRP_fnc_fidelityShort) + "|" + _wantLife);
    BRP_fidelityLines = BRP_fidelityLines + 1;
};

// One frame of the recorder. It is stated as a named function so the headless
// bootstrap can call it from its clock loop, where no EachFrame handler runs.
BRP_fnc_fidelityFrame = {
    if (!BRP_fidelityOn || {isNil "BRP_actors"}) exitWith {};
    if (isNil "BRP_chunk") exitWith {};
    private _ids = keys BRP_actors;
    private _count = count _ids;
    if (_count == 0) exitWith {};
    if (isNil "BRP_fidelityChunk") then {BRP_fidelityChunk = -2;};
    // A chunk edge is where the recording places one motion sample an actor. The
    // sweep takes every actor at that frame, so each recorded sample has a
    // played-back sample at its own time; the rotation covers the time between.
    if (BRP_chunk != BRP_fidelityChunk) then {
        BRP_fidelityChunk = BRP_chunk;
        // The census states which recorded actors playback instantiated. A
        // recorded actor that never appears here was never created by the
        // viewer, so it is not a missing sample; an actor the census names and
        // the lines never sample is.
        private _census = [];
        { _census pushBack (str _x); } forEach _ids;
        diag_log ("FID|census|" + (str _count) + "|" + (_census joinString ","));
        if (BRP_playing && {!BRP_loading} && {BRP_seekRequest < 0}) then {
            private _sweep = BRP_fidelitySweep min _count;
            for "_i" from 0 to (_sweep - 1) do {
                [_ids select _i] call BRP_fnc_fidelityLine;
            };
        };
    } else {
        // The rotation follows replay time, not wall time: a tick is a whole
        // second of the replay, so the same replay names the same actor at the
        // same time in every run, which is what makes two runs comparable.
        private _tick = floor (BRP_time / 1000);
        if (isNil "BRP_fidelityTick") then {BRP_fidelityTick = _tick - 1;};
        if (_tick <= BRP_fidelityTick) exitWith {};
        BRP_fidelityTick = _tick;
        // A held clock, a load and a seek are not playback: a sample taken then
        // would weigh a stale frame against a different recorded time.
        if (!BRP_playing || {BRP_loading} || {BRP_seekRequest >= 0}) exitWith {};
        private _take = BRP_fidelityPerTick min _count;
        for "_i" from 0 to (_take - 1) do {
            private _id = _ids select ((_tick * BRP_fidelityPerTick + _i) mod _count);
            [_id] call BRP_fnc_fidelityLine;
        };
    };
};
BRP_fidelityEH = addMissionEventHandler ["EachFrame", {call BRP_fnc_fidelityFrame;}];

BRP_fidelityEndEH = addMissionEventHandler ["Ended", {
    diag_log format ["FID|end|lines=%1|seconds=%2|skipped=%3", BRP_fidelityLines, round (diag_tickTime - BRP_fidelityStart), BRP_fidelitySkipped];
}];
