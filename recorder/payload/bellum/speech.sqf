// Optional engine-sourced speech layer. BIS_fnc_kbTellLocal reports every spoken
// line through the scripted event handler below. No engine event covers say3D,
// directSay, radio or chat, so nothing else is attempted.
if (!BAR_recordReplayState) exitWith {};
BAR_speechRows = 0;
BAR_speechSounds = createHashMap;
// One config lookup per sentence name. An unresolved line is cached as "".
BAR_fnc_speechSound = {
    params ["_sentence"];
    private _cached = BAR_speechSounds getOrDefault [_sentence, "?"];
    if (_cached != "?") exitWith {_cached};
    private _path = "";
    // Both mission layouts occur: topic directly under CfgSentences, and a
    // container level above the topic.
    private _roots = ("true" configClasses (missionConfigFile >> "CfgSentences")) + ("true" configClasses (configFile >> "CfgSentences"));
    private _topics = [];
    {
        _topics pushBack _x;
        {_topics pushBack _x;} forEach ("true" configClasses _x);
    } forEach _roots;
    {
        private _cfg = _x >> "Sentences" >> _sentence;
        if (!isClass _cfg) then {_cfg = _x >> _sentence;};
        if (isClass _cfg) exitWith {
            private _sound = getArray (_cfg >> "sound");
            if (count _sound > 0 && {(_sound select 0) isEqualType ""}) then {_path = _sound select 0;};
        };
    } forEach _topics;
    BAR_speechSounds set [_sentence, _path];
    _path
};
BAR_fnc_speechChannel = {
    params ["_channel"];
    if (isNil "_channel") exitWith {""};
    if (_channel isEqualType "") exitWith {_channel};
    if (_channel isEqualType 0) exitWith {str _channel};
    ""
};
BAR_fnc_speech =
{
    params ["_from", "_to", "_sentence", "_channel"];
    if (!isServer || {!BAR_accepting} || {isNil "BAR_fnc_queue"} || {isNil "BAR_startTime"}) exitWith {};
    if (!(_from isEqualType objNull) || {isNull _from}) exitWith {};
    private _id = _from getVariable ["BAR_id", -1];
    if (_id < 0) exitWith {};
    private _name = if (_sentence isEqualType "") then {_sentence} else {str _sentence};
    if (_name == "") exitWith {};
    // The event names no topic, so the sound is resolved across the mission's topics.
    private _sound = [_name] call BAR_fnc_speechSound;
    if (["speech", call BAR_fnc_ms, _id, toArray _name, toArray ([_channel] call BAR_fnc_speechChannel), toArray _sound] call BAR_fnc_queue) then {BAR_speechRows = BAR_speechRows + 1;};
};
private _register = missionNamespace getVariable ["BIS_fnc_addScriptedEventHandler", nil];
// Absence of the scripted handler is a supported configuration, not a fault.
if (isNil "_register") exitWith {diag_log "BELLUM_SPEECH|handler=absent|recording=off";};
[missionNamespace, "BIS_fnc_kbTellLocal_played", BAR_fnc_speech] call _register;
diag_log "BELLUM_SPEECH|handler=present|recording=on";
