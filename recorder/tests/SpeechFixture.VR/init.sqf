// Disposable speech fixture: two units, one CfgSentences sentence and one scripted
// conversation call. A compiled .bikb conversation is required for BIS_fnc_kbTell to
// reach its sentence loop, so the fixture also emits the exact call that
// Conversations\fn_kbTellLocal.sqf makes, with the same four arguments:
//   [missionNamespace,"BIS_fnc_kbTellLocal_played",[_from,_to,_sentence,_channel],true]
if (!isServer) exitWith {};
[] spawn {
    waitUntil {sleep 0.2; !isNil "BAR_fnc_finishSession"};
    private _group = createGroup [west,true];
    private _speaker = _group createUnit ["B_Soldier_F",[120,125,0],[],0,"NONE"];
    private _listener = _group createUnit ["B_Soldier_F",[123,125,0],[],0,"NONE"];
    waitUntil {sleep 0.2; (_speaker getVariable ["BAR_id",-1])>=0 && {(_listener getVariable ["BAR_id",-1])>=0}};
    private _handler = !isNil "BAR_fnc_speech";
    private _sound = if (_handler) then {["SpeechLine1"] call BAR_fnc_speechSound} else {""};
    diag_log format ["DRQA_SPEECH_CONFIG|handler=%1|sound=%2",_handler,_sound];
    sleep 1;
    ["SpeechTopic","SpeechContainer","SpeechLine1"] spawn BIS_fnc_kbTell;
    sleep 2;
    [missionNamespace,"BIS_fnc_kbTellLocal_played",[_speaker,_listener,"SpeechLine1","DIRECT"],true] call BIS_fnc_callScriptedEventHandler;
    sleep 1;
    ["SpeechTopic","SpeechContainer",nil] spawn BIS_fnc_kbTell;
    sleep 3;
    diag_log format ["DRQA_SPEECH|rows=%1|handler=%2|sound=%3",missionNamespace getVariable ["BAR_speechRows",-1],_handler,_sound];
    call BAR_fnc_finishSession;
    diag_log "DRQA_DONE";
};
