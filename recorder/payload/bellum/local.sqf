call compile preprocessFileLineNumbers "bellum\grenades.sqf";
BAR_localQueue = []; BAR_traces = []; BAR_shotId = 0; BAR_localDropped = 0;
// Projectiles the engine created, held until the fired path has had its turn.
BAR_createdPending = []; BAR_createdSeen = 0; BAR_createdRejects = 0; BAR_createdDuplicates = 0;
BAR_fnc_localPush = {
    if (!(missionNamespace getVariable ["BAR_accepting",true])) exitWith {};
    if (!isServer && {[_this select 0,[_this select 1]] call BAR_fnc_txPush}) exitWith {};
    if (count BAR_localQueue < 2048) then { BAR_localQueue pushBack _this; }
    else { BAR_localDropped = BAR_localDropped + 1; ["eventQueueFull",1,[count BAR_localQueue]] call BAR_fnc_deliveryNote; };
};
// Projectile state: carrier, entity ID, shot ID, start ms, kind, last ASL(dm),
// ended flag, point capture enabled, last point timestamp.
// Retained anchor and pending observations are state slots 9 and 10.
BAR_fnc_storeTracePoint = {
    params ["_a", "_t", "_z", "_flag"];
    if (_a select 7) then {
        [_a select 0, ["b", _t, _a select 1, _a select 2] + _z + [_a select 3, _flag]] call BAR_fnc_localPush;
    };
    _a set [9, [_t, _z]];
    _a set [10, []];
};
// Surface class dictionary is local to a shooter AND its current network owner.
BAR_fnc_surfaceFlag={
    params ["_trace","_surface"];
    if (_surface=="" || {count _surface>120}) exitWith {1};
    private _unit=_trace select 0;
    private _cache=_unit getVariable ["BAR_surfaceTypes",createHashMap];
    private _entry=_cache getOrDefault [_surface,[]];
    if (_entry isEqualTo [] && {count _cache>=256}) exitWith {1};
    if (_entry isEqualTo []) then {
        _entry=[count _cache,-100];_cache set [_surface,_entry];
        _unit setVariable ["BAR_surfaceTypes",_cache];
    };
    if (diag_tickTime-(_entry select 1)>10) then {
        [_unit,["gt",call BAR_fnc_ms,_trace select 1,_entry select 0,clientOwner,2,toArray ("@" + _surface)]] call BAR_fnc_localPush;
        _entry set [1,diag_tickTime];
    };
    32+256*clientOwner+(_entry select 0)
};
BAR_fnc_projectilePoint = {
    params ["_p", "_pos", ["_flag", 0]];
    private _a = _p getVariable ["BAR_projectile", []];
    if (count _a == 0 || {_a select 6}) exitWith {};
    private _t = call BAR_fnc_ms;
    // Limit repeated HitPart callbacks while preserving distinct bounce points.
    private _z = _pos apply {round (_x * 10)};
    if (_flag == 0 && {_t == (_a select 8)} && {_z isEqualTo (_a select 5)}) exitWith {};
    _a set [5, _z]; _a set [8, _t];
    // In-game playback uses native gunfire, confirmed bullet impacts and grenade
    // paths. Ordinary bullet flight/deflection samples are unused by its exporter.
    if (!BAR_recordFlight && {!BAR_browserExport} && {(_a select 4)==0}) exitWith {
        if (_flag==1 || {_flag>=4}) then {[_a,_t,_z,_flag] call BAR_fnc_storeTracePoint;};
    };
    private _anchor = _a select 9;
    private _pending = _a select 10;
    private _dt = _t - (_anchor select 0);
    private _tolerance = 10 * (if ((_a select 4) == 1) then {BAR_grenadeError} else {BAR_traceError});
    private _bad = _dt <= 0;
    if (_dt > 0) then {
        {
            private _f = ((_x select 0) - (_anchor select 0)) / _dt;
            private _pred = (_anchor select 1) vectorAdd ((_z vectorDiff (_anchor select 1)) vectorMultiply _f);
            if ((_pred vectorDistance (_x select 1)) > _tolerance) exitWith {_bad = true;};
        } forEach _pending;
    };
    if ((_bad || {_flag > 0}) && {count _pending > 0}) then {
        private _last = _pending select ((count _pending) - 1);
        [_a, _last select 0, _last select 1, 0] call BAR_fnc_storeTracePoint;
    };
    if (!BAR_adaptiveTraces || {_flag > 0} || {_t - ((_a select 9) select 0) >= BAR_traceMaxGap * 1000}) then {
        [_a, _t, _z, _flag] call BAR_fnc_storeTracePoint;
    } else {
        (_a select 10) pushBack [_t, _z];
    };
};
BAR_fnc_projectileEnd = {
    params ["_p", "_pos", "_exploded", ["_reason", 0]];
    private _a = _p getVariable ["BAR_projectile", []];
    if (count _a == 0 || {_a select 6}) exitWith {};
    [_p, _pos, 3] call BAR_fnc_projectilePoint;
    _a set [6, true];
    [_a select 0, [if (_exploded) then {"x"} else {"e"}, call BAR_fnc_ms, _a select 1, _a select 2] +
        (_a select 5) + [_a select 3, if (_exploded) then {_a select 4} else {_reason}]] call BAR_fnc_localPush;
};
// A created projectile has no weapon behind it, so parameter 8 overrides the
// gunner and parameter 9 carries the [ms, pos, velocity] sample taken when the
// engine reported the projectile.
BAR_fnc_fired = {
    params ["_unit", "_weapon", "_muzzle", "_mode", "_ammo", "_mag", "_projectile",
        ["_gunner", objNull], ["_sample", []]];
    if (isNull _projectile) exitWith {};
    private _carrier=_unit;
    private _mounted=false;
    if (_unit isKindOf "CAManBase") then {
        private _vehicle=objectParent _unit;
        if (!isNull _vehicle) then {
            _mounted=_weapon in (_vehicle weaponsTurret (_vehicle unitTurret _unit));
        };
    } else {
        if (!isNull _gunner) then {_carrier=_gunner};
        _mounted=true;
    };
    if (!local _carrier || {_projectile getVariable ["BAR_shotCaptured",false]}) exitWith {};
    // Both callbacks can see a mounted shot. The local gunner records the projectile once.
    _unit=_carrier;
    private _id = _unit getVariable ["BAR_id", -1]; if (_id < 0) exitWith {};
    _projectile setVariable ["BAR_shotCaptured",true];
    BAR_shotId = BAR_shotId + 1;
    // Sequence scoped by shooter entity; timestamp and shot id disambiguate ownership transfers.
    private _sid = BAR_shotId;
    private _t = call BAR_fnc_ms;
    private _pos = _projectile call BAR_fnc_pos;
    private _vel = (velocity _projectile) apply {round (_x * 10)};
    if (count _sample == 3) then {_t = _sample select 0; _pos = _sample select 1; _vel = _sample select 2;};
    private _shot=["s", _t, _id, _sid] + _pos + _vel;
    // Pack two ASCII characters per small integer. Cache the suffix for automatic fire.
    // A created projectile has no weapon, so there is no accessory state to read.
    private _items=if (_mounted || {_weapon == ""}) then {[]} else {_unit weaponAccessories _weapon};
    private _identity=[_weapon,if (_muzzle==_weapon) then {""} else {_muzzle},_mode,_mag,if ((_items param [0,""])=="") then {"0"} else {"1"}];
    private _cache=_unit getVariable ["BAR_lastFxIdentity",[]];
    if (_cache isEqualTo [] || {!((_cache select 0) isEqualTo _identity)} || {(_cache select 1)!=_mounted}) then {
        private _bytes=toArray (_identity joinString "|");
        private _suffix=[if (_mounted) then {-2} else {-1}];
        if (count _bytes<=480 && {_bytes findIf {_x<32 || {_x>126}}<0} && {{_x==124} count _bytes==4}) then {
            for "_i" from 0 to (count _bytes-1) step 2 do {_suffix pushBack ((_bytes select _i)*128+(_bytes param [_i+1,0]))};
        } else {_suffix=[]};
        _cache=[_identity,_mounted,_suffix]; _unit setVariable ["BAR_lastFxIdentity",_cache];
    };
    _shot append (_cache select 2);
    [_unit, _shot] call BAR_fnc_localPush;
    private _sim = toLower getText (configFile >> "CfgAmmo" >> _ammo >> "simulation");
    // Thrown objects include smoke/chemlights; only Explode confirms a detonation.
    private _grenade = _weapon == "Throw" || {_sim in ["shotgrenade", "shotsmoke", "shotsmokex"]};
    private _kind = if (_grenade) then {1} else {0};
    private _typeRef = if (_grenade || {BAR_traceProjectiles}) then {[_unit,_id,_sid,_t,_ammo,_mag] call BAR_fnc_grenadeType} else {[]};
    [_unit, ["q", _t, _id, _sid, _kind, _t] + _typeRef] call BAR_fnc_localPush;
    private _count = {(_x select 1) == _kind && {!isNull (_x select 0)}} count BAR_traces;
    private _limit = if (_grenade) then {BAR_grenadeLimit} else {BAR_traceLimit};
    if ((BAR_traceProjectiles || {_grenade}) && {_count < _limit}) then {
        _projectile setVariable ["BAR_projectile", [_unit, _id, _sid, _t, _kind, _pos, false, true, _t, [_t, _pos], []]];
        BAR_traces pushBack [_projectile, _kind, diag_tickTime];
        _projectile addEventHandler ["HitPart", {params ["_p","_hit","_owner","_pos","_v","_normal","_components","_radius",["_surface",""]];
            private _trace=_p getVariable ["BAR_projectile",[]];
            if (count _trace>0) then {[_p,_pos,[_trace,_surface] call BAR_fnc_surfaceFlag] call BAR_fnc_projectilePoint;};}];
        _projectile addEventHandler ["Deflected", {params ["_p", "_pos"]; [_p, _pos, 2] call BAR_fnc_projectilePoint;}];
        _projectile addEventHandler ["Explode", {params ["_p", "_pos"]; [_p, _pos, true] call BAR_fnc_projectileEnd;}];
        _projectile addEventHandler ["Deleted", {
            params ["_p"];
            private _a = _p getVariable ["BAR_projectile", []];
            if (count _a > 0) then {
                private _pos = if (isNull _p) then {(_a select 5) apply {_x / 10}} else {getPosASL _p};
                [_p, _pos, false] call BAR_fnc_projectileEnd;
            };
        }];
    } else {
        if (BAR_traceProjectiles || {_grenade}) then {BAR_localDropped = BAR_localDropped + 1;};
        [_unit, ["e", _t, _id, _sid] + _pos + [_t, 1]] call BAR_fnc_localPush;
    };
};
// No per-projectile spawned scripts. Sampling is round-robin and bounded to
// eight points per 50 ms tick by default; events capture intervening contacts.
BAR_traceCursor = 0; BAR_lastTraceTick = -1;
addMissionEventHandler ["EachFrame", {
    // Claim a created projectile only after the fired path has had its turn, so
    // a shot that "Fired"/"FiredMan" also reports keeps its weapon identity.
    if (count BAR_createdPending > 0) then {
        private _keep = [];
        {
            // The engine and ACE set shot parents just after creation, so the
            // shooter is resolved here, not in the event handler.
            _x params ["_at", "_p", "_sample"];
            if (!isNull _p) then {
                if (_p getVariable ["BAR_shotCaptured", false]) then {
                    BAR_createdDuplicates = BAR_createdDuplicates + 1;
                } else {
                    if (diag_tickTime - _at < 0.15) then {_keep pushBack _x;} else {
                        private _unit = (getShotParents _p) param [1, objNull];
                        if (isNull _unit || {(_unit getVariable ["BAR_id", -1]) < 0}) then {
                            BAR_createdRejects = BAR_createdRejects + 1;
                        } else {
                            [_unit, "", "", "", typeOf _p, "", _p, objNull, _sample] call BAR_fnc_fired;
                        };
                    };
                };
            };
        } forEach BAR_createdPending;
        BAR_createdPending = _keep;
    };
    if (diag_tickTime - BAR_lastTraceTick < BAR_traceInterval) exitWith {};
    BAR_lastTraceTick = diag_tickTime;
    BAR_traces = BAR_traces select {
        private _p = _x select 0;
        !isNull _p && {!((_p getVariable ["BAR_projectile", [objNull,0,0,0,0,[],true]]) select 6)}
    };
    private _n = count BAR_traces;
    if (_n == 0) exitWith {};
    for "_i" from 1 to (BAR_traceSamplesPerTick min _n) do {
        BAR_traceCursor = BAR_traceCursor mod _n;
        (BAR_traces select BAR_traceCursor) params ["_p", "_kind", "_born"];
        BAR_traceCursor = BAR_traceCursor + 1;
        private _a = _p getVariable ["BAR_projectile", []];
        if (count _a > 0) then {
            if (BAR_traceSeconds > 0 && {diag_tickTime - _born > BAR_traceSeconds}) then {
                [_p, getPosASL _p, false, 3] call BAR_fnc_projectileEnd;
                BAR_localDropped = BAR_localDropped + 1;
            } else {
                if (local (_a select 0)) then {if (BAR_recordFlight || {BAR_browserExport} || {_kind==1}) then {[_p, getPosASL _p] call BAR_fnc_projectilePoint;};}
                else {[_p, getPosASL _p, false, 2] call BAR_fnc_projectileEnd; BAR_localDropped = BAR_localDropped + 1;};
            };
        };
    };
}];
BAR_fnc_hook = {
    if (!(_this getVariable ["BAR_hooked", false]) && {_this isKindOf "AllVehicles" || {_this isKindOf "CAManBase"}}) then {
        _this setVariable ["BAR_hooked", true];
        // A transfer can occur just after the periodic registry scan.
        // Register the new owner immediately, but leave sampling to the normal clock.
        if (BAR_recordReplayState) then {
            _this addEventHandler ["Local", {
                params ["_unit","_mine"];
                if (isNil "BAR_captureObjects" || {!BAR_accepting}) exitWith {};
                private _id=_unit getVariable ["BAR_id",-1];
                if (_id>=0) then {
                    BAR_captureDue deleteAt _id;
                    BAR_captureCache deleteAt _id;
                };
                if (_mine) then {
                    BAR_captureObjects pushBackUnique _unit;
                    BAR_registryRevision=(missionNamespace getVariable ["BAR_registryRevision",0])+1;
                };
            }];
        };
        if (BAR_recordShots) then {
            _this addEventHandler [if (_this isKindOf "CAManBase") then {"FiredMan"} else {"Fired"}, { _this call BAR_fnc_fired; }];
        };
    };
};
// Attach on every machine, execute only at the owner: ownership can migrate without re-hooking.
// EntityCreated passes the created object directly (not an argument array).
addMissionEventHandler ["EntityCreated", { _this call BAR_fnc_hook; }];

// ProjectileCreated reports every projectile the engine creates, including one
// made by script with no weapon behind it. A projectile with no shooter, or a
// shooter with no recorder identity, is counted and skipped. The handler sits on
// every machine and acts only where the projectile is local: the creating one.
if (BAR_recordShots && {isNil "BAR_projectileCreatedEH"}) then {
    BAR_projectileCreatedEH = true;
    addMissionEventHandler ["ProjectileCreated", {
        params ["_projectile"];
        if (isNull _projectile || {!local _projectile} || {!BAR_accepting}) exitWith {};
        BAR_createdSeen = BAR_createdSeen + 1;
        if (_projectile getVariable ["BAR_shotCaptured", false]) exitWith {
            BAR_createdDuplicates = BAR_createdDuplicates + 1;
        };
        if (count BAR_createdPending >= 2048) exitWith {BAR_createdRejects = BAR_createdRejects + 1;};
        BAR_createdPending pushBack [diag_tickTime, _projectile,
            [call BAR_fnc_ms, _projectile call BAR_fnc_pos, (velocity _projectile) apply {round (_x * 10)}]];
    }];
};

// ACE advanced throwing makes its throwable with createVehicle and launches it
// with setVelocity, so "FiredMan"/"Fired" never run for it. ProjectileCreated
// above reports that projectile on its own; these two callbacks remain for
// engines before 2.10 and run only where CBA and the ACE throw function exist.
// Pair ACE's preparation and release callbacks once on the owning machine.
if (BAR_recordShots && {!isNil "CBA_fnc_addEventHandler"} && {!isNil "ace_advanced_throwing_fnc_throw"}) then {
    ["ace_advanced_throwing_throwFiredXEH", {
        if (count _this<7) exitWith {};
        private _obj=_this select 6;
        if (_obj isEqualType objNull && {!isNull _obj} && {(_this select 0) isEqualType objNull} && {local (_this select 0)}) then {
            _obj setVariable ["BAR_throwArgs",+_this];
        };
    }] call CBA_fnc_addEventHandler;
    ["ace_throwableThrown", {
        params [["_unit",objNull,[objNull]],["_obj",objNull,[objNull]]];
        if (isNull _obj || {isNull _unit} || {!local _unit}) exitWith {};
        private _args=_obj getVariable ["BAR_throwArgs",[]];
        if (count _args>=7 && {(_args select 0) isEqualTo _unit}) then {
            _obj setVariable ["BAR_throwArgs",nil];
            _args call BAR_fnc_fired;
        };
    }] call CBA_fnc_addEventHandler;
};

// Reconciliation catches entities created before this script and JIP.
[] spawn {
    while {true} do {
        { _x call BAR_fnc_hook; } forEach (entities [["AllVehicles", "CAManBase"], [], true, true]);
        sleep 3;
    };
};
private _lastView = -1;
private _lastLoss = diag_tickTime;
while {true} do {
    if (BAR_browserExport && {hasInterface} && {!isNull player} && {local player} && {diag_tickTime - _lastView >= 0.5}) then {
        private _id = player getVariable ["BAR_id", -1];
        if (_id >= 0) then {
            private _v = getCameraViewDirection player;
            // Engine optics angle; approximate cone, not visibility/occlusion or exact profile HFOV.
            [player, ["v", call BAR_fnc_ms, _id, round ((_v select 0) atan2 (_v select 1)),
                round asin (_v select 2), round ((getObjectFOV player) * 1000)]] call BAR_fnc_localPush;
        };
        _lastView = diag_tickTime;
    };
    private _pending = [];
    // Event handlers append unscheduled; swap rather than clear their new data.
    isNil {_pending = BAR_localQueue; BAR_localQueue = [];};
    private _groups = createHashMap;
    {
        _x params ["_u", "_r"];
        if (!isNull _u && {local _u}) then {
            private _key = netId _u;
            private _g = _groups getOrDefault [_key, [_u, []]];
            (_g select 1) pushBack _r; // bounded queue; 32-row packetization below.
            _groups set [_key, _g];
        } else {BAR_localDropped=BAR_localDropped+1; ["eventCarrierLost",1,[netId _u,_r select 0,_r select 1]] call BAR_fnc_deliveryNote;};
    } forEach _pending;
    if (diag_tickTime - _lastLoss >= 10 && {count _groups > 0}) then {
        private _g = _groups get ((keys _groups) select 0);
        if (count (_g select 1) < 128) then {
            (_g select 1) pushBack ["loss", call BAR_fnc_ms, (_g select 0) getVariable ["BAR_id", -1], BAR_localDropped];
            _lastLoss = diag_tickTime;
        };
    };
    {
        _y params ["_carrier", "_rows"];
        for "_offset" from 0 to ((count _rows) - 1) step 32 do {
            private _batch = [_carrier, _rows select [_offset, 32]];
            if (isServer) then { _batch call BAR_fnc_receive; }
            else {
                if (!(_batch call BAR_fnc_txPush)) then {
                    {if (count BAR_localQueue<2048) then {BAR_localQueue pushBack [_carrier,_x];} else {BAR_localDropped=BAR_localDropped+1; ["eventRetentionFull",1] call BAR_fnc_deliveryNote;};} forEach (_batch select 1);
                };
            };
        };
    } forEach _groups;
    sleep BAR_traceInterval;
};

