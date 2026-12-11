// Additional in-game replay channel. Observes state; never changes gameplay.
// Loaded on every machine before server/local loops start.
BAR_richQueue = [];
BAR_richQueuedRows=0;
BAR_accepting=true;
BAR_richDropped = 0;
BAR_richRevision = 0;
BAR_richRates = createHashMap;
// Server-authored capture does not need to round-trip through a client sender.
// This entry is NOT whitelisted for remote execution. Recheck locality at admission.
BAR_fnc_richPush = {
    params ["_object", "_rows"];
    if (!BAR_accepting || {isRemoteExecuted}) exitWith {false};
    if (isNull _object || {!local _object}) exitWith {BAR_richDropped=BAR_richDropped+count _rows; ["captureOwnershipChanged",count _rows,[netId _object]] call BAR_fnc_deliveryNote; false};
    private _id=_object getVariable ["BAR_id",-1];
    if (_id<0 || {(_rows findIf {(_x select 2)!=_id})>=0}) exitWith {BAR_richDropped=BAR_richDropped+count _rows; false};
    if (isServer && {!isNil "BAR_queue"}) exitWith {
        private _ok=false;
        isNil {
            // Match the existing server ownership rule, including SP locality.
            if (BAR_running && {local _object} && {!isMultiplayer || {owner _object==2}}) then {
                _ok=_rows call BAR_fnc_queueRows;
            } else {BAR_richDropped=BAR_richDropped+count _rows;};
        };
        _ok
    };
    [_object,_rows] call BAR_fnc_ownerQueuePush
};
// Shared owner queue; also exercised separately by the stress harness.
BAR_fnc_ownerQueuePush = {
    params ["_object","_rows"];
    if (!isServer) exitWith {[_object,_rows] call BAR_fnc_txPush;};
    if (!BAR_accepting || {isRemoteExecuted} || {isNull _object} || {!local _object}) exitWith {false};
    private _id=_object getVariable ["BAR_id",-1];
    if (_id<0 || {(_rows findIf {(_x select 2)!=_id})>=0}) exitWith {false};
    private _ok = false;
    isNil {
        if (BAR_richQueuedRows + count _rows <= BAR_replayQueueLimit) then {
            BAR_richQueue pushBack [_object,_rows,0];
            BAR_richQueuedRows=BAR_richQueuedRows+count _rows; _ok=true;
        } else {BAR_richDropped=BAR_richDropped+count _rows;};
    };
    _ok
};
BAR_fnc_richFragments = {
    params ["_t", "_id", "_kind", "_value"];
    private _bytes = if (count _this > 4) then {_this select 4} else {toArray str _value};
    if (count _bytes > 65536) exitWith {BAR_richDropped = BAR_richDropped + 1; ["stateTooLarge",1,[_id,_kind,count _bytes]] call BAR_fnc_deliveryNote; []};
    private _rev = 0;
    isNil {BAR_richRevision = BAR_richRevision + 1; _rev = BAR_richRevision;};
    private _width = if ((_bytes findIf {_x > 255}) < 0) then {128} else {64};
    private _parts = ceil (count _bytes / _width);
    private _rows = [];
    for "_i" from 0 to (_parts - 1) do {
        _rows pushBack ["rs", _t, _id, clientOwner, _rev, _kind, _i, _parts, _bytes select [_i * _width, _width]];
    };
    _rows
};
// Called only by the existing authenticated receiver after carrier ownership is checked.
BAR_fnc_receiveRich = {
    params ["_object", "_r", "_sender"];
    private _tag = _r param [0, ""];
    private _valid = false;
    if (_tag == "rm" && {count _r in [18,21,26,29,31]}) then {
        _valid = true;
        {if (!(_x isEqualType 0) || {!finite _x} || {_x != round _x} || {abs _x > 1e9}) then {_valid = false;};} forEach (_r select [1]);
    };
    if (_tag == "rs" && {count _r == 9}) then {
        _valid = true;
        {if (!(_x isEqualType 0) || {!finite _x} || {_x != round _x} || {_x < 0} || {_x > 1e9}) then {_valid = false;};} forEach (_r select [1,7]);
        if (_valid) then {
            _valid = (_r select 3) == _sender && {(_r select 5) in [0,1,2,5]} && {(_r select 7) >= 1} && {(_r select 7) <= 1024} && {(_r select 6) < (_r select 7)} && {(_r select 8) isEqualType []} && {count (_r select 8) <= 256};
            if (_valid) then {{if (!(_x isEqualType 0) || {!finite _x} || {_x != round _x} || {_x < 0} || {_x > 1114111}) then {_valid = false;};} forEach (_r select 8);};
        };
    };
    if (!_valid) exitWith {};
    if ((_r select 2) != (_object getVariable ["BAR_id", -1])) exitWith {BAR_dropped=BAR_dropped+1; ["legacyEntityMismatch",1] call BAR_fnc_lossReason;};
    private _age=(call BAR_fnc_ms)-(_r select 1);
    if (abs _age>10000) then {["legacyAgeAccepted",1,[_sender,_r select 2,_tag,_age]] call BAR_fnc_deliveryNote;};
    private _rate = BAR_richRates getOrDefault [_sender, [diag_tickTime, 0]];
    if (diag_tickTime - (_rate select 0) >= 1) then {_rate = [diag_tickTime, 0];};
    if ((_rate select 1) < BAR_replayRateLimit) then {
        if (_tag == "rs") then {_r call BAR_fnc_stageState;} else {_r call BAR_fnc_queue;};
    } else {BAR_dropped = BAR_dropped + 1; ["richRate",1] call BAR_fnc_lossReason;};
    _rate set [1, (_rate select 1) + 1]; BAR_richRates set [_sender, _rate];
};
BAR_fnc_vehicleLampTag = {
    params ["_o"];
    if (_o in (missionNamespace getVariable ["C2_patrolTigers",[]]) && {!isNil "C2_fnc_vehiclePowerAvailable"}) exitWith {
        [[1,(_o getVariable ["C2_patrolLightsOn",false]) && {[_o] call C2_fnc_vehiclePowerAvailable},round ((BAR_startTime mod 1.2)*1000)]]
    };
    if (_o in (missionNamespace getVariable ["C2_spotlightHelis",[]]) && {!isNil "C2_fnc_heliLightsAvailable"}) exitWith {
        private _power=[_o] call C2_fnc_heliLightsAvailable;
        private _guns=_power && {_o getVariable ["C2_gunLightsEnabled",true]};
        private _lit=if (_guns) then {(allTurrets [_o,false]) select {_o getVariable [format ["C2_gunLight_%1",_x],true]}} else {[]};
        [[2,_power && {_o getVariable ["C2_searchlightOn",true]},_lit]]
    };
    []
};
// Unknown (-1) is distinct from raised (0). Keep the last reliable
// helmet reading while an optic, turret or remote camera owns the view.
BAR_fnc_nvgPosition = {
    params ["_o"];
    private _item=hmd _o;
    if (_item=="") exitWith {_o setVariable ["BAR_nvgLast",nil]; -1};
    private _mode=currentVisionMode _o;
    private _obscured=(_o==player && {cameraView=="GUNNER" || {cameraOn!=_o && {cameraOn!=vehicle _o}}});
    if (!isNull objectParent _o && {_o!=player}) then {_obscured=true;};
    if (_obscured || {_mode>1}) exitWith {
        private _last=_o getVariable ["BAR_nvgLast",[]];
        if ((_last param [0,""])==_item) then {_last select 1} else {-1}
    };
    _o setVariable ["BAR_nvgLast",[_item,_mode]];
    _mode
};
BAR_fnc_richVisual = {
    params ["_o"];
    private _man = _o isKindOf "CAManBase";
    private _parent = objectParent _o;
    private _weapon = currentWeapon _o;
    [alive _o, round (damage _o * 1000),
        if (_man) then {lifeState _o} else {""},
        if (_man) then {stance _o} else {""},
        if (_man) then {animationState _o} else {""},
        _o getVariable ["ACE_isUnconscious", false],
        _o getVariable ["ace_captives_isHandcuffed", false],
        _o getVariable ["ace_captives_isSurrendering", false],
        captive _o, if (_man) then {isForcedWalk _o} else {false},
        _parent getVariable ["BAR_id", -1], if (_man) then {assignedVehicleRole _o} else {[]},
        _weapon, currentMuzzle _o, currentWeaponMode _o,
        _o isFlashlightOn _weapon, _o isIRLaserOn _weapon,
        isEngineOn _o, isLightOn _o, isCollisionLightOn _o,
        simulationEnabled _o, isObjectHidden _o, isPlayer _o,
        if (_man && {!isNull _parent}) then {_parent getCargoIndex _o} else {-1},
        if (_man) then {gestureState _o} else {""},
        if (_man) then {face _o} else {""},
        if (_man) then {speaker _o} else {""}] +
        (if (!_man) then {
            private _tag=[_o] call BAR_fnc_vehicleLampTag;
            if ((toLower typeOf _o) find "alessio">=0 && {!isNil "C2_fnc_vehiclePowerAvailable"}) then {
                if (_tag isEqualTo []) then {_tag=[[]]};
                _tag pushBack [_o getVariable ["C2A_longBeams",false],[_o] call C2_fnc_vehiclePowerAvailable,_o animationPhase "lamp1",_o animationPhase "lamp2"];
            };
            _tag
        } else {[if (!isNull _parent) then {_parent unitTurret _o} else {[]},[_o] call BAR_fnc_nvgPosition]})
};
if (!BAR_recordReplayState) exitWith {};
call compile preprocessFileLineNumbers "bellum\vehicle-capture.sqf";
// Every field, quantization, observer and refresh policy below is retained from v73.
BAR_captureCache=createHashMap; BAR_captureDue=createHashMap;
BAR_captureObjects=[]; BAR_captureCursor=0;
BAR_captureFrames=0; BAR_captureSamples=0; BAR_captureMissed=0;
BAR_captureMS=0; BAR_captureMaxMS=0; BAR_captureLateMaxMS=0;
BAR_captureBudgetMS=(missionNamespace getVariable ["BAR_captureBudgetMS",4]) max 1 min 8;
// Cache the config scan per vehicle class. Model animation names and logical
// control names are different namespaces, even when their spellings coincide.
BAR109_fnc_vehicleLayout = {
    params ["_o","_legacy"];
    if (isNil "BAR109_layoutCache") then {BAR109_layoutCache=createHashMap};
    private _class = typeOf _o;
    private _layout = BAR109_layoutCache getOrDefault [_class,[]];
    if (_layout isNotEqualTo []) exitWith {_layout};
    private _parts = ["door","hatch","ramp","tailgate","canopy","gear","podvoz","klap","flap","airbrake","spoiler","tailhook","wingfold","foldwing"];
    private _mechanical = {
        params ["_name"];
        (_parts findIf {_name find _x >= 0}) >= 0
    };
    private _cfg = configOf _o;
    private _doors=[];private _users=[];
    {
        private _name=toLower configName _x;
        private _type=toLower getText (_x >> "source");
        if (_type=="door") then {_doors pushBackUnique _name};
        if (_type=="user" && {[_name] call _mechanical}) then {_users pushBackUnique _name};
    } forEach configProperties [_cfg >> "AnimationSources","isClass _x",true];
    private _gear = getNumber (_cfg >> "gearRetracting") > 0 && {_o isKindOf "Air"};
    private _model = _legacy + ((animationNames _o select {[toLower _x] call _mechanical}) - _legacy);
    private _tags = (_doors apply {"brd:"+_x}) + (_users apply {"bru:"+_x});
    if (_gear) then {_tags pushBack "brg:gear"};
    private _names = _model + _tags;
    _layout = [_model,_doors,_users,_gear,"["+str _names+","];
    BAR109_layoutCache set [_class,_layout];
    _layout
};
BAR109_fnc_vehicleValues = {
    params ["_o","_layout"];
    _layout params ["_model","_doors","_users","_gear"];
    private _values = _model apply {round ((_o animationPhase _x)*10000)};
    {_values pushBack round ((_o doorPhase _x)*10000)} forEach _doors;
    {_values pushBack round ((_o animationSourcePhase _x)*10000)} forEach _users;
    if (_gear) then {_values pushBack round ((_o animationSourcePhase "gear")*10000)};
    _values
};

BAR_fnc_captureActor={
    params ["_o","_id","_start"];
                [_o] call BAR_fnc_observeVehicleDamage;
                [_o] call BAR_fnc_observeSling;
                if (_o isKindOf "CAManBase" && {!(_o getVariable ["BAR_animObserver",false])}) then {
                    _o setVariable ["BAR_animObserver",true];
                    _o addEventHandler ["AnimStateChanged",{
                        params ["_unit","_anim"];
                        if (!local _unit || {isNil "BAR_startTime"}) exitWith {};
                        private _entity=_unit getVariable ["BAR_id",-1];
                        if (_entity<0) exitWith {};
                        private _v=[_unit] call BAR_fnc_richVisual; _v set [4,_anim];
                        [_unit,[call BAR_fnc_ms,_entity,0,_v] call BAR_fnc_richFragments] call BAR_fnc_richPush;
                    }];
                };
                // Last pose, last write, pending stationary endpoint, visual, loadout, equipment deadline, damage.
                private _c = BAR_captureCache getOrDefault [_id, [[], -100, [], [], [], -1, []]];
                private _t = call BAR_fnc_ms;
                private _motion = ((getPosASL _o) apply {round (_x * 100)}) + ((velocity _o) apply {round (_x * 100)}) +
                    ((vectorDir _o) apply {round (_x * 10000)}) + ((vectorUp _o) apply {round (_x * 10000)}) +
                    ((if (_o isKindOf "CAManBase") then {eyeDirection _o} else {vectorDir _o}) apply {round (_x * 10000)});
                // Compact phase samples, separate from change-only names/loadouts.
                private _phase = [-1,-1,1000];
                private _weaponDir=vectorDir _o;
                private _blend=[1000,1000];
                if (_o isKindOf "CAManBase") then {
                    private _moves = getUnitMovesInfo _o;
                    _phase = [round ((_moves select 0)*10000),round ((_moves select 5)*10000),round (getAnimSpeedCoef _o*1000)];
                    if (currentWeapon _o!="") then {_weaponDir=_o weaponDirection currentWeapon _o;};
                    private _mount=objectParent _o;
                    if (!isNull _mount) then {
                        private _path=_mount unitTurret _o;
                        if (count _path>0 && {_path select 0>=0}) then {
                            private _gun=_mount currentWeaponTurret _path;
                            if (_gun!="") then {_weaponDir=_mount weaponDirection _gun;};
                        };
                    };
                    _blend=[round ((_moves select 3)*1000),round ((_moves select 8)*1000)];
                };
                _motion append _phase;
                _motion append (_weaponDir apply {round (_x*10000)});
                _motion append _blend;
                _motion append ((getPosWorld _o) apply {round (_x*100)});
                private _drive=[-1,-1000];
                if (_o isKindOf "LandVehicle" || {_o isKindOf "Air"} || {_o isKindOf "Ship"}) then {_drive=[round (_o getSoundController "rpm"),round ((_o getSoundController "thrust")*1000)];};
                _motion append _drive;
                private _row = ["rm", _t, _id] + _motion;
                if (!(_motion isEqualTo (_c select 0)) || {_start - (_c select 1) >= BAR_heartbeat}) then {
                    private _rows = [];
                    if !((_c select 2) isEqualTo []) then {_rows pushBack (_c select 2);};
                    _rows pushBack _row;
                    if ([_o, _rows] call BAR_fnc_richPush) then {_c set [0,_motion]; _c set [1,_start]; _c set [2,[]];};
                } else {_c set [2,_row];};
                private _visual = [_o] call BAR_fnc_richVisual;
                if (!(_visual isEqualTo (_c select 3))) then {
                    private _rows = [_t,_id,0,_visual] call BAR_fnc_richFragments;
                    if (count _rows > 0 && {[_o,_rows] call BAR_fnc_richPush}) then {_c set [3,_visual]; _o setVariable ["BAR_visualRefresh",_start+5];};
                };
                // Vehicle model animations at 5 Hz, capped and change-only. Names are cached per object.
                if (!(_o isKindOf "CAManBase") && {_start>=(_o getVariable ["BAR_vehicleNext",0])}) then {
                    private _names=_o getVariable ["BAR_vehicleNames",[]];
                    if (isNil {_o getVariable "BAR_vehicleNames"}) then {
                        private _all=animationNames _o;
                        // Damage/hide variants used to consume the wheel budget before steering/suspension.
                        private _priority=_all select {
                            private _n=toLower _x;
                            (_n find "damage"<0) && {_n find "destruct"<0} && {_n find "hide"<0} && {
                                (_n find "wheel">=0)||{_n find "steer">=0}||{_n find "damper">=0}||{_n find "susp">=0}||{_n find "rotor">=0}||{_n find "prop">=0}||{_n find "vrtule">=0}||{_n find "door">=0}||{_n find "turret">=0}
                            }
                        };
                        private _power=if (_o isKindOf "Air") then {_priority select {private _n=toLower _x; (_n find "rotor">=0)||{_n find "prop">=0}||{_n find "vrtule">=0}}} else {[]};
                        _names=(_power+(_priority-_power)+(_all-_priority)) select [0,BAR_vehicleAnimationLimit];
                        _o setVariable ["BAR_vehicleNames",_names];
                        private _layout=[_o,_names] call BAR109_fnc_vehicleLayout;
                        _o setVariable ["BAR109_layout",_layout];
                        _o setVariable ["BAR_vehicleNamePrefix",_layout select 4];
                        if (count _all>BAR_vehicleAnimationLimit) then {diag_log format ["BELLUM: animation capture capped at %1 for %2 (%3 available)",BAR_vehicleAnimationLimit,typeOf _o,count _all];};
                    };
                    private _values=[_o,_o getVariable "BAR109_layout"] call BAR109_fnc_vehicleValues;
                    // An absent previous sample and an empty first sample must remain distinguishable.
                    if (!(_values isEqualTo (_o getVariable ["BAR_vehicleLastValues",false]))) then {
                        private _bytes = toArray ((_o getVariable "BAR_vehicleNamePrefix") + str _values + "]");
                        private _rows=[_t,_id,5,[],_bytes] call BAR_fnc_richFragments;
                        if (count _rows>0 && {[_o,_rows] call BAR_fnc_richPush}) then {_o setVariable ["BAR_vehicleLastValues",_values]; _o setVariable ["BAR_vehicleHeartbeat",_start+5];};
                    };
                    _o setVariable ["BAR_vehicleNext",_start+0.2];
                };
                // Slow expensive inventory/hitpoint queries; actual changes only are written.
                if (_start >= (_c select 5) || {_o getVariable ["BAR_damageDirty",false]}) then {
                    _o setVariable ["BAR_damageDirty",false];
                    if (_o isKindOf "CAManBase") then {
                        // Normalize rounds within magazines: shot events carry firing;
                        // avoid rewriting an entire inventory just for each spent round.
                        private _loadout = getUnitLoadout [_o,true];
                        if (!(_loadout isEqualTo (_c select 4))) then {
                            private _rows = [_t,_id,1,_loadout] call BAR_fnc_richFragments;
                            if (count _rows > 0 && {[_o,_rows] call BAR_fnc_richPush}) then {_c set [4,_loadout]; _o setVariable ["BAR_loadoutRefresh",_start+30];};
                        };
                    };
                    private _damage = getAllHitPointsDamage _o;
                    if (!(_damage isEqualTo (_c select 6))) then {
                        private _rows = [_t,_id,2,_damage] call BAR_fnc_richFragments;
                        if (count _rows > 0 && {[_o,_rows] call BAR_fnc_richPush}) then {_c set [6,_damage]; _o setVariable ["BAR_damageRefresh",_start+15];};
                    };
                    _c set [5,_start + BAR_replayEquipmentInterval];
                };

    BAR_captureCache set [_id,_c];
};
[] spawn {
    waitUntil {sleep 0.1; !isNil "BAR_startTime"};
    call compile preprocessFileLineNumbers "bellum\replay-ace.sqf";
    // Discovery stays scheduled. It never reads actor poses or runs inside the frame budget.
    private _lastStats=diag_tickTime;
    BAR_captureEH=addMissionEventHandler ["EachFrame",{
        if (!BAR_accepting) exitWith {removeMissionEventHandler ["EachFrame",BAR_captureEH];};
        private _frameStart=diag_tickTime;
        private _count=count BAR_captureObjects; private _visited=0;
        while {_visited<_count && {(diag_tickTime-_frameStart)*1000<BAR_captureBudgetMS}} do {
            if (BAR_captureCursor>=_count) then {BAR_captureCursor=0;};
            private _o=BAR_captureObjects select BAR_captureCursor;
            BAR_captureCursor=BAR_captureCursor+1; _visited=_visited+1;
            private _id=_o getVariable ["BAR_id",-1];
            if (!isNull _o && {local _o} && {_id>=0}) then {
                private _now=diag_tickTime;
                private _due=BAR_captureDue getOrDefault [_id,-1];
                if (_now>=_due) then {
                    if (_due<0) then {_due=_now;};
                    private _late=(_now-_due) max 0;
                    private _missed=floor (_late/BAR_replayInterval);
                    BAR_captureMissed=BAR_captureMissed+_missed;
                    BAR_captureLateMaxMS=BAR_captureLateMaxMS max (_late*1000);
                    [_o,_id,_now] call BAR_fnc_captureActor;
                    BAR_captureSamples=BAR_captureSamples+1;
                    // Advance the original phase, not completion time. Never invent catch-up poses.
                    BAR_captureDue set [_id,_due+(_missed+1)*BAR_replayInterval];
                };
            };
        };
        private _ms=(diag_tickTime-_frameStart)*1000;
        BAR_captureFrames=BAR_captureFrames+1; BAR_captureMS=BAR_captureMS+_ms;
        BAR_captureMaxMS=BAR_captureMaxMS max _ms;
    }];
    while {BAR_accepting} do {
        private _revision=missionNamespace getVariable ["BAR_registryRevision",0];
        private _found=entities [["CAManBase", "LandVehicle", "Air", "Ship"], [], true, false];
        private _seen=createHashMap;
        _found=_found select {!isNull _x && {local _x} && {(_x getVariable ["BAR_id",-1])>=0}};
        {_seen set [_x getVariable ["BAR_id",-1],true];} forEach _found;
        // Publish registry and retire caches atomically relative to the frame callback.
        isNil {
            // Keep any handoff received while this scheduled scan was suspended.
            if (_revision!=(missionNamespace getVariable ["BAR_registryRevision",0])) exitWith {};
            {if !(_seen getOrDefault [_x,false]) then {BAR_captureCache deleteAt _x; BAR_captureDue deleteAt _x;};} forEach keys BAR_captureCache;
            BAR_captureObjects=_found;
        };
        if (diag_tickTime-_lastStats>=10) then {
            diag_log format ["BELLUM_CAPTURE74|%1",[clientOwner,count BAR_captureObjects,BAR_captureSamples,BAR_captureMissed,BAR_captureLateMaxMS,BAR_captureMS,BAR_captureMaxMS]];
            if (isServer) then {["replayStats",call BAR_fnc_ms,clientOwner,count BAR_captureCache,round BAR_captureMaxMS,BAR_richQueuedRows,BAR_richDropped] call BAR_fnc_queue;};
            _lastStats=diag_tickTime;
        };
        sleep 1;
    };
};
// FIFO bundles retain their original packet admission, ownership and receiver checks.
BAR_ownerSenderActive=false; BAR_ownerSenderLoss=0;
BAR_ownerSenderFrames=0; BAR_ownerSenderRows=0; BAR_ownerSenderMS=0; BAR_ownerSenderMaxMS=0;
[] spawn {
    waitUntil {sleep 0.1; !isNil "BAR_startTime" && {!isNil "BAR_fnc_receive" || {!isServer}}};
    if (!BAR_accepting) exitWith {};
    BAR_ownerSenderActive=true;
    BAR_ownerSenderEH=addMissionEventHandler ["EachFrame",{
        if (!BAR_ownerSenderActive || {!BAR_accepting && {BAR_richQueuedRows==0}}) exitWith {
            BAR_ownerSenderActive=false;
            removeMissionEventHandler ["EachFrame",BAR_ownerSenderEH];
        };
        private _sent=0; private _started=diag_tickTime;
        private _budget=if (BAR_richQueuedRows>1000) then {4} else {if (BAR_richQueuedRows>256) then {2} else {1}};
        // Budget is checked between <=32-row packets; a packet can exceed it.
        while {_sent<512 && {count BAR_richQueue>0} && {(diag_tickTime-_started)*1000<_budget}} do {
            private _bundle=[]; private _part=[];
            isNil {
                if (count BAR_richQueue>0) then {
                    _bundle=BAR_richQueue select 0;
                    _bundle params ["_object","_rows","_offset"];
                    _part=_rows select [_offset,32];
                    BAR_richQueuedRows=BAR_richQueuedRows-count _part;
                    _bundle set [2,_offset+count _part];
                    if ((_bundle select 2)>=count _rows) then {BAR_richQueue deleteAt 0;};
                };
            };
            if (count _bundle>0) then {
                private _object=_bundle select 0;
                if (!isNull _object && {local _object}) then {
                    if (isServer) then {[_object,_part] call BAR_fnc_receive;} else {[_object,_part] remoteExecCall ["BAR_fnc_receive",2];};
                    if (BAR_richDropped>BAR_ownerSenderLoss) then {
                        private _loss=[_object,[["loss",call BAR_fnc_ms,_object getVariable ["BAR_id",-1],BAR_richDropped+(missionNamespace getVariable ["BAR_localDropped",0])]]];
                        if (isServer) then {_loss call BAR_fnc_receive;} else {_loss remoteExecCall ["BAR_fnc_receive",2];};
                        BAR_ownerSenderLoss=BAR_richDropped;
                    };
                } else {BAR_richDropped=BAR_richDropped+count _part;};
                _sent=_sent+count _part;
            };
        };
        private _ms=(diag_tickTime-_started)*1000;
        BAR_ownerSenderFrames=BAR_ownerSenderFrames+1; BAR_ownerSenderRows=BAR_ownerSenderRows+_sent;
        BAR_ownerSenderMS=BAR_ownerSenderMS+_ms; BAR_ownerSenderMaxMS=BAR_ownerSenderMaxMS max _ms;
    }];
};
