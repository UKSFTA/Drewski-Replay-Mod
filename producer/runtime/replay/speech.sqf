// Recorded speech. Each row is one spoken line: time, actor, sentence, channel,
// sound path. The path comes from the recorded mission's CfgSentences, so this
// client plays a line only when the file and the actor exist here.
BRP_speechIds = [];
BRP_speechSources = [];
BRP_speechPlayed = 0;
BRP_speechSkipped = 0;
BRP_speechStop = {
    {stopSound _x;} forEach BRP_speechIds;
    {if (!isNull _x) then {deleteVehicle _x;};} forEach BRP_speechSources;
    BRP_speechIds = [];
    BRP_speechSources = [];
};
BRP_fnc_speech = {
    params ["_r"];
    if (BRP_loading || {!BRP_playing} || {BRP_seekRequest >= 0} || {!(call BRP_fnc_transportLive)}) exitWith {};
    private _id = _r select 2;
    private _sentence = _r param [3, ""];
    private _sound = toLower (_r param [5, ""]);
    private _o = BRP_actors getOrDefault [_id, objNull];
    private _file = if (_sound == "") then {""} else {[_sound] call BRP_fnc_audioFile};
    private _playsFile = _file != "" && {fileExists _file} && {!isNull _o};
    // A sentence name that is also a CfgSounds class is the only fallback.
    private _class = if (_playsFile || {_sentence == ""}) then {""} else {
        if (isClass (missionConfigFile >> "CfgSounds" >> _sentence)) then {_sentence} else {
            if (isClass (configFile >> "CfgSounds" >> _sentence)) then {_sentence} else {""};
        };
    };
    if (!_playsFile && {_class == ""}) then {
        BRP_speechSkipped = BRP_speechSkipped + 1;
        if (BRP_speechSkipped == 1) then {diag_log format ["Drewski Replay Mod speech: first silent line %1 (%2); count reported at round end",_sentence,_sound];};
    } else {
        if (_playsFile) then {
            BRP_speechIds pushBack (playSound3D [_file,_o,false,getPosASL _o,1,1,300]);
        } else {
            if (alive _o) then {BRP_speechSources pushBack (_o say3D [_class,300,1,true]);};
        };
        BRP_speechPlayed = BRP_speechPlayed + 1;
        // Bound the stop list: a line long past its start cannot still be audible.
        if (count BRP_speechIds > 32) then {BRP_speechIds deleteAt 0;};
        if (count BRP_speechSources > 32) then {private _old = BRP_speechSources deleteAt 0; if (!isNull _old) then {deleteVehicle _old;};};
    };
};
