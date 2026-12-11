// A manual seek reconstructs the final state before creating models. No transient
// effects, historical equipment changes or intermediate boarding are replayed.
BR102_fnc_receiveSeek={
    if (!hasInterface || {!isRemoteExecuted} || {remoteExecutedOwner!=2}) exitWith {};
    if ((_this param [0,-1])==BRP_seekGeneration) then {BR102_seekReply=_this;};
};
BR102_fnc_reduceSeek={
    params ["_r"];
    private _id=_r select 2;
    private _tag=_r select 0;
    if (_tag=="f" || {_tag=="sling"} || {_tag=="speech"}) exitWith {};
    if (_tag=="s" && {_id==-1}) exitWith {[_r select 4] call BRP_fnc_environment;};
    if (_tag=="g") exitWith {BRP_context deleteAt _id;};
    private _c=BRP_context getOrDefault [_id,[_id,[],[],[-1,-1,-1,-1,-1],-1,false]];
    switch _tag do {
        case "e": {_c set [1,_r];};
        case "m": {_c set [2,_r];};
        case "s": {private _kind=_r select 3;(_c select 3) set [if (_kind>=4) then {_kind-1} else {_kind},_r select 4];};
        case "k"; case "a": {
            private _dead=_tag=="k" || {!(_r select 3)};
            if (_dead && {!(_c select 5)}) then {_c set [4,_r select 1];};if (!_dead) then {_c set [4,-1];};
            _c set [5,_dead];
        };
    };
    BRP_context set [_id,_c];
};
