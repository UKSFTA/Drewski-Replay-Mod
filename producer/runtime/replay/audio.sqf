// Local replay audio. Config lookups are cached; no config text is executed.
BRP_audioFiles=createHashMap;
BRP_fnc_audioFile={
    params ["_file"];
    if (_file=="") exitWith {""};
    private _cached=BRP_audioFiles getOrDefault [_file,"?"];
    if (_cached!="?") exitWith {_cached};
    private _out=_file;
    // Addon sounds must not receive the leading slash that v2.6 added to every path.
    while {(_out select [0,1])=="\"} do {_out=_out select [1];};
    private _lower=toLower _out;
    if (_lower find ".wss"<0 && {_lower find ".ogg"<0} && {_lower find ".wav"<0}) then {
        {if (fileExists (_out+_x)) exitWith {_out=_out+_x;};} forEach [".wss",".ogg",".wav"];
    };
    BRP_audioFiles set [_file,_out]; _out
};

// Native sound-only vehicle: playSound3D does not follow moving emitters.
BRP_fnc_stopEngineAudio={
    params ["_o"];
    private _source=_o getVariable ["BRP_engineSource",objNull];
    if (!isNull _source) then {_source engineOn false; deleteVehicle _source;};
    _o setVariable ["BRP_engineSource",objNull];
};
BRP_fnc_prepareEngineAudio={params ["_o"]; _o setVariable ["BRP_engineSource",objNull];};
BRP_fnc_engineAudioFrame={
    private _voices=0;
    {
        private _o=_x;
        if (_o getVariable ["BRP_nativePower",false]) then {if (!isNull (_o getVariable ["BRP_engineSource",objNull])) then {[_o] call BRP_fnc_stopEngineAudio;};} else {
        if (_o isKindOf "LandVehicle" || {_o isKindOf "Ship"}) then {
            private _c=BRP_context getOrDefault [_o getVariable "BRP_id",[]];
            private _v=if (count _c>0) then {[(_c select 3) select 0] call BRP_fnc_payload} else {[]};
            private _on=BRP_playing && {!BRP_loading} && {BRP_seekRequest<0} && {count _v>17} && {_v select 17} && {_voices<8} && {!isObjectHidden _o} && {!(_o getVariable ["BRP_dead",false])} && {(_o distance BRP_camera)<([800, 1500] select (_o isKindOf "Ship"))};
            if (!_on) then {[_o] call BRP_fnc_stopEngineAudio;} else {
                _voices=_voices+1;
                private _source=_o getVariable ["BRP_engineSource",objNull];
                if (isNull _source) then {
                    _source=createVehicleLocal [typeOf _o,ASLToAGL getPosWorld _o,[],0,"CAN_COLLIDE"];
                    _source allowDamage false; _source hideObject true;
                    _source setVariable ["BRP_soundOnly",true];
                    _source setFuel 1;
                    {_source disableCollisionWith _y;} forEach BRP_actors;
                    _source engineOn true;
                    _o setVariable ["BRP_engineSource",_source];
                    diag_log format ["Drewski Replay Mod native engine emitter: %1",typeOf _o];
                };
                // Native loaded SoundSets, including JSRS. The visible vehicle keeps
                // its recorded placement and disabled physics. No crew in the emitter.
                private _p=getPosWorld _o; private _d=vectorDir _o; private _u=vectorUp _o;
                private _v=_o getVariable ["BRP_replayVelocity",[0,0,0]];
                _source setVelocityTransformation [_p,_p,_v,_v,_d,_d,_u,_u,1,[0,0,0]];
                if (!isEngineOn _source) then {_source engineOn true;};
                // Exact throttle/RPM is not recoverable from older captures.
            };
        };
        };
    } forEach BR102_vehicles;
};
