// Native vehicle presentation; recorded transforms remain the trajectory authority.
// No wheel-name-to-rotation guesses, custom sounds, or model-specific prop scripts.
BRP_fnc_replayBrakes={
    params ["_o","_rolling"];
    private _supported=_o getVariable ["BRP_brakeSupported",-1];
    if (_supported isEqualType 0) then {
        _supported=toLower getText (configFile >> "CfgVehicles" >> typeOf _o >> "simulation") in ["carx","tankx"];
        _o setVariable ["BRP_brakeSupported",_supported];
    };
    if (!_supported) exitWith {};
    if (_rolling) then {
        if (isNil {_o getVariable "BRP_brakeSaved"}) then {_o setVariable ["BRP_brakeSaved",brakesDisabled _o];};
        // Driver braking can re-enable autobrake. Check each rendered frame,
        // independently of the slower driver-order loop; only write when needed.
        if (!(brakesDisabled _o)) then {_o disableBrakes true;};
    } else {
        private _saved=_o getVariable ["BRP_brakeSaved",-1];
        if (_saved isEqualType true) then {
            _o disableBrakes _saved;
            _o setVariable ["BRP_brakeSaved",nil];
        };
    };
};
BRP_fnc_releasePowerDriver={
    params ["_driver"];
    if (isNull _driver) exitWith {};
    private _saved=_driver getVariable ["BRP_powerAI",[]];
    if (count _saved==2) then {
        doStop _driver;
        {if (_saved select _forEachIndex) then {_driver enableAI _x;} else {_driver disableAI _x;};} forEach ["MOVE","PATH"];
        _driver setVariable ["BRP_powerAI",nil];
    };
};
BRP_fnc_removePowerHelper={
    params ["_o"];
    private _helper=_o getVariable ["BRP_powerHelper",objNull];
    if (!isNull _helper) then {moveOut _helper; deleteVehicle _helper;};
    _o setVariable ["BRP_powerHelper",objNull];
};
BRP_fnc_stopPowertrain={
    params ["_o"];
    [_o,false] call BRP_fnc_replayBrakes;
    private _driver=_o getVariable ["BRP_powerDriver",objNull];
    if (!isNull _driver && {objectParent _driver==_o || {isNull objectParent _driver}}) then {[_driver] call BRP_fnc_releasePowerDriver;};
    [_o] call BRP_fnc_removePowerHelper;
    _o forceSpeed -1;
    _o engineOn false;
};
BRP_fnc_freezePowertrains={
    {
        if (simulationEnabled _x && {_x getVariable ["BRP_nativePower",false]}) then {[_x,false] call BRP_fnc_replayBrakes; _x enableSimulation false; _x setVelocity [0,0,0];};
    } forEach BR102_vehicles;
};
// Hold last authoritative transform while the scheduled loader swaps its tables.
// Native sound/rotor clocks remain running; never disable simulation for streaming.
BRP_fnc_holdPowertrains={
    {
        private _pose=_x getVariable ["BRP_powerTransform",[]];
        if (count _pose==4 && {_x getVariable ["BRP_nativePower",false]}) then {
            _pose params ["_p","_v","_d","_u"];
            _x setVelocityTransformation [_p,_p,_v,_v,_d,_d,_u,_u,1,[0,0,0]];
            _x setPosWorld _p;
            _x setVelocity _v;
        };
    } forEach BR102_vehicles;
};
// A recorded crew class can be absent. Take an unarmed man of the vehicle's own
// faction instead of a fixed pilot, and cache the pick per faction.
BRP_fnc_crewFallback={
    params ["_faction"];
    if (isNil "BRP_crewCache") then {BRP_crewCache=createHashMap;};
    private _cached=BRP_crewCache getOrDefault [_faction,false];
    if (_cached isEqualType "") exitWith {_cached};
    private _base=configFile >> "CfgVehicles";
    private _best=""; private _bestScore=-1;
    for "_i" from 0 to (count _base)-1 do {
        private _cfg=_base select _i;
        if (getNumber (_cfg >> "scope")==2 && {getText (_cfg >> "simulation")=="soldier"} && {getText (_cfg >> "faction")==_faction}) then {
            private _score=(if (getNumber (_cfg >> "isUAV")==0) then {2} else {0}) + (if ((getArray (_cfg >> "weapons")) isEqualTo []) then {1} else {0});
            if (_score>_bestScore) then {_best=configName _cfg; _bestScore=_score;};
        };
        if (_bestScore>=3) exitWith {};
    };
    BRP_crewCache set [_faction,_best];
    _best
};
BRP_fnc_powertrain={
    params ["_o","_velocity"];
    private _native=(_o isKindOf "Air" || {_o isKindOf "LandVehicle"} || {_o isKindOf "Ship"}) && {!(_o getVariable ["BRP_dead",false])};
    _o setVariable ["BRP_nativePower",_native];
    // A replayed aircraft is flown by its recorded transform, never by the native
    // engine controller. Starting the engine on an aircraft whose pilot seat holds
    // a recorded puppet crashes the client (C0000005) on the first placement, with
    // or without an AI order and with or without a forced speed. An AI move order
    // also fights the transform that owns the pose, so aircraft keep their engine
    // controller and pilot AI off; the model, its animation and its placement stay
    // native. The engine starts only after the first recorded pose is committed.
    private _air=_o isKindOf "Air";
    if (_air) then {
        if (isNil "BRP_airNote") then {BRP_airNote=createHashMap;};
        private _airClass=typeOf _o;
        if !(BRP_airNote getOrDefault [_airClass,false]) then {
            BRP_airNote set [_airClass,true];
            diag_log format ["DREWSKI_POWER|class=%1|air=transform-driven|engineController=off|reason=native engine start crashes the client",_airClass];
        };
    };
    if (!_native) exitWith {
        [_o,false] call BRP_fnc_replayBrakes;
        if (!isNull (_o getVariable ["BRP_powerDriver",objNull])) then {[_o] call BRP_fnc_stopPowertrain; _o setVariable ["BRP_powerDriver",objNull];};
        _o enableSimulation false;
    };
    private _engine=_o getVariable ["BRP_recordedEngine",false];
    private _speed=vectorMagnitude _velocity;
    if (!_engine) then {
        if (isEngineOn _o) then {_o engineOn false;};
        private _old=_o getVariable ["BRP_powerDriver",objNull];
        if (!isNull _old && {objectParent _old==_o} && {_old checkAIFeature "MOVE"}) then {doStop _old; _old disableAI "MOVE"; _old disableAI "PATH";};
        [_o] call BRP_fnc_removePowerHelper;
    };
    private _run=(call BRP_fnc_transportLive) && {_engine || {_speed>0.02} || {diag_tickTime<(_o getVariable ["BRP_turretActiveUntil",-1]) || {diag_tickTime<(_o getVariable ["BR109_doorUntil",-1])}}};
    [_o,_run && {_speed>0.02}] call BRP_fnc_replayBrakes;
    if ((simulationEnabled _o)!=_run) then {_o enableSimulation _run;};
    if (!_run) exitWith {};
    // Bounded controller updates, separate from frame-rate transform interpolation.
    private _stamp=[_engine,driver _o];
    if (diag_tickTime<(_o getVariable ["BRP_powerNext",-1]) && {_stamp isEqualTo (_o getVariable ["BRP_powerStamp",[]])}) exitWith {};
    _o setVariable ["BRP_powerNext",diag_tickTime+0.5];
    private _driver=driver _o;
    private _previous=_o getVariable ["BRP_powerDriver",objNull];
    if (_previous!=_driver && {!isNull _previous} && {objectParent _previous==_o || {isNull objectParent _previous}}) then {[_previous] call BRP_fnc_releasePowerDriver;};
    // An engine-on empty vehicle still needs an AI controller. Never replace a
    // recorded driver: seat() removes this invisible local agent before boarding.
    // An aircraft has no native engine controller, so it needs no helper pilot.
    if (_engine && {!_air} && {isNull _driver} && {getNumber (configFile >> "CfgVehicles" >> typeOf _o >> "hasDriver")>0}) then {
        private _class=getText (configFile >> "CfgVehicles" >> typeOf _o >> "crew");
        if (!isClass (configFile >> "CfgVehicles" >> _class)) then {
            _class=[getText (configFile >> "CfgVehicles" >> typeOf _o >> "faction")] call BRP_fnc_crewFallback;
        };
        if (_class=="") then {
            // An honest gap beats a pilot who looks wrong for the vehicle.
            private _faction=getText (configFile >> "CfgVehicles" >> typeOf _o >> "faction");
            if (isNil "BRP_crewWarned") then {BRP_crewWarned=createHashMap;};
            if !(BRP_crewWarned getOrDefault [_faction,false]) then {
                BRP_crewWarned set [_faction,true];
                diag_log format ["DREWSKI_CREW|faction=%1|none",_faction];
            };
        } else {
            _driver=createAgent [_class,getPosATL _o,[],0,"CAN_COLLIDE"];
            _driver hideObject true; _driver allowDamage false; _driver disableAI "ALL"; _driver enableAI "ANIM";
            removeAllWeapons _driver; _driver setCaptive true;
            _driver moveInDriver _o;
            if (driver _o!=_driver) then {deleteVehicle _driver; _driver=objNull;} else {_o setVariable ["BRP_powerHelper",_driver];};
        };
    };
    _o setVariable ["BRP_powerDriver",_driver];
    _o setVariable ["BRP_powerStamp",[_engine,_driver]];
    if (!isNull _driver && {!_air}) then {
        if (isNil {_driver getVariable "BRP_powerAI"}) then {_driver setVariable ["BRP_powerAI",[_driver checkAIFeature "MOVE",_driver checkAIFeature "PATH"]];};
        if (_engine) then {
            _driver enableAI "MOVE"; _driver enableAI "PATH";
            if (diag_tickTime>=(_o getVariable ["BRP_powerOrderNext",-1]) || {_previous!=_driver}) then {
                private _heading=if (_speed>1) then {vectorNormalized _velocity} else {vectorDir _o};
                private _ahead=(_speed*5) max 30;
                if (_o isKindOf "Car") then {
                    // CarX needs a driving path, not merely an aircraft-style
                    // destination. Stop the normal AI once before taking path control.
                    if (_previous!=_driver || {!(_o getVariable ["BRP_carPathReady",false])}) then {doStop _driver; _o setVariable ["BRP_carPathReady",true];};
                    if (_speed>0.5) then {
                        private _points=[];
                        {private _point=ASLToAGL ((getPosASL _o) vectorAdd (_heading vectorMultiply (_ahead*_x))); _point pushBack (_speed*BRP_rate); _points pushBack _point;} forEach [1,2];
                        _o setDriveOnPath _points;
                    } else {doStop _driver; _o setVariable ["BRP_carPathReady",false];};
                } else {_driver doMove (ASLToAGL ((getPosASL _o) vectorAdd (_heading vectorMultiply _ahead)));};
                _o setVariable ["BRP_powerOrderNext",diag_tickTime+2];
            };
        } else {doStop _driver; _driver disableAI "MOVE"; _driver disableAI "PATH";};
    };
    if (_engine && {fuel _o<0.01}) then {_o setFuel 1;};
    // AI throttle is requested via desired speed. This is an approximation for old
    // captures, not a claim of recovered throttle/RPM. Small idle demand keeps RHS
    // C-130 engines awake on the ground without asking for takeoff power. A forced
    // speed contradicts the recorded velocity that the transform applies each
    // frame, so aircraft are left on their default speed behaviour.
    private _demand=if (_speed<0.5) then {0.001} else {_speed*BRP_rate+2};
    if (!_air) then {_o forceSpeed (if (_engine) then {_demand} else {-1});};
    // An aircraft's engine starts only once its first recorded pose is committed,
    // so the flight model never runs against the pose it was created with.
    _o engineOn (_engine && {!_air || {!isNil {_o getVariable "BRP_powerTransform"}}});
    [_o,_run && {_speed>0.02}] call BRP_fnc_replayBrakes;
    // On-demand inspection only, not a per-frame log or automatic success claim.
    _o setVariable ["BRP_powerStatus",[_engine,isEngineOn _o,simulationEnabled _o,!isNull _driver,_speed,_o getSoundController "rpm",_o getSoundController "thrust"]];
};
