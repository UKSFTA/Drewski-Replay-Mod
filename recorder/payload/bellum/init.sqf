// Execute once on EVERY machine from mission init.sqf, including headless clients.
if (!isNil "BAR_started") exitWith {};
BAR_started = true;
call compile preprocessFileLineNumbers "bellum\config.sqf";
// Engine facts, shared with local.sqf.
// productVersion returns [name, nameShort, version, buildNumber, ...] and the
// version is scaled by 100: 2.22 reads as 222.
// ProjectileCreated arrived in Arma 3 2.10, so an older build cannot raise it
// and its capture would be quietly incomplete. A value that does not parse
// leaves the capability on, because an unknown version is no proof that the
// event is missing. The version is an argument so a probe mission can exercise
// every branch of this check.
BAR_fnc_engineFacts = {
    params [["_pv", productVersion]];
    private _text = str _pv;
    private _projectiles = true;
    private _parsed = false;
    if (_pv isEqualType [] && {count _pv > 3} && {(_pv select 2) isEqualType 0} && {(_pv select 3) isEqualType 0}) then {
        private _scaled = floor (_pv select 2);
        private _minor = _scaled mod 100;
        private _minorText = str _minor;
        if (_minor < 10) then {_minorText = "0" + _minorText};
        _text = format ["%1.%2.%3", floor (_scaled / 100), _minorText, floor (_pv select 3)];
        _projectiles = _scaled >= 210;
        _parsed = true;
    };
    [_parsed, _text, _projectiles]
};
BAR_engineFacts = [productVersion] call BAR_fnc_engineFacts;
BAR_engineProjectiles = BAR_engineFacts select 2;
// Named so a probe mission can exercise the registration decision with a fixed
// version, since the engine under test cannot be downgraded.
BAR_fnc_engineCanProjectiles = { missionNamespace getVariable ["BAR_engineProjectiles", true] };
// Named for the same reason: a probe passes fixed facts and the log line for
// every branch is produced by the same code the recorder runs.
BAR_fnc_engineLog = {
    params [["_facts", BAR_engineFacts]];
    if (!(_facts select 0)) exitWith {
        diag_log format ["BELLUM_ENGINE|version=%1|projectiles=unknown", _facts select 1];
    };
    if (_facts select 2) exitWith {
        diag_log format ["BELLUM_ENGINE|version=%1|projectiles=available", _facts select 1];
    };
    diag_log format ["BELLUM_ENGINE|version=%1|projectiles=unavailable|minVersion=2.10", _facts select 1];
    diag_log "BELLUM_ENGINE|consequence=a thrown or script-created projectile is not captured";
};
BAR_verifiedShotSuffixes=createHashMap;
BAR_fnc_validShot = {
    params ["_r"];
    if (count _r>11 && {(_r select 10) in [-1,-2]}) exitWith {
        if (count _r>251) exitWith {false};
        private _suffix=_r select [10];
        if (_suffix isEqualTo (BAR_verifiedShotSuffixes getOrDefault [_r select 2,[]])) exitWith {true};
        private _separators=0;
        private _valid=true;
        for "_i" from 11 to (count _r-1) do {
            private _word=_r select _i;
            if (!(_word isEqualType 0) || {!finite _word} || {_word!=floor _word} || {_word<0} || {_word>16383}) exitWith {_valid=false};
            private _first=floor (_word/128);private _last=_word mod 128;
            if (_first<32 || {_first>126} || {_last>126} || {_last<32 && {!(_last==0 && {_i==count _r-1})}}) exitWith {_valid=false};
            if (_first==124) then {_separators=_separators+1};
            if (_last==124) then {_separators=_separators+1};
        };
        if (!_valid || {_separators!=4}) exitWith {false};
        if (count BAR_verifiedShotSuffixes>=1024) then {BAR_verifiedShotSuffixes=createHashMap};
        BAR_verifiedShotSuffixes set [_r select 2,_suffix]; true
    };
    (count _r==10 || {count _r>=12 && {count _r<=131} && {(_r select 10) isEqualType 0} && {(_r select 10)>=1 && {(_r select 10)<=72}} && {floor (_r select 10)==(_r select 10)} && {count _r>=11+(_r select 10)} && {count _r-11-(_r select 10)<=48} && {(_r select [11]) findIf {!(_x isEqualType 0) || {_x!=floor _x} || {_x<32} || {_x>126}}<0}})};
BAR_fnc_ms = { round ((serverTime - BAR_startTime) * 1000) };
BAR_fnc_codes = { toArray ((_this select [0, 48])) };
BAR_fnc_pos = { (getPosASL _this) apply { round (_x * 10) } };
BAR_fnc_lossReason = {params ["_reason","_count"]; BAR_lossReasons set [_reason,(BAR_lossReasons getOrDefault [_reason,0])+_count]; if (!isNil "BAR_fnc_deliveryNote") then {[_reason,_count,[count BAR_queue,diag_fps]] call BAR_fnc_deliveryNote;};};
BAR_fnc_queueRows = {
    private _rows=_this; private _ok=false;
    isNil {
        if (count BAR_queue + count _rows <= BAR_queueLimit) then {
            // The writer holds a batch until the queue has waited BAR_batchAge, measured
            // from arrival: a row reaches here already older than that after delivery.
            if (count BAR_queue==0) then {BAR_queueHeadAt=diag_tickTime;};
            BAR_queue append _rows; _ok=true;
        }
        else {BAR_dropped=BAR_dropped+count _rows; ["serverQueue",count _rows] call BAR_fnc_lossReason;};
    }; _ok
};
BAR_fnc_queue = {[_this] call BAR_fnc_queueRows;};
call compile preprocessFileLineNumbers "bellum\delivery.sqf";
call compile preprocessFileLineNumbers "bellum\replay-capture.sqf";
call compile preprocessFileLineNumbers "bellum\speech.sqf";
if (isServer) then {
    call compile preprocessFileLineNumbers "bellum\wire.sqf";
    BAR_startTime = serverTime; publicVariable "BAR_startTime";
    BAR_queue = []; BAR_queueHeadAt = 0; BAR_dropped = 0; BAR_seq = 0; BAR_seqHigh = 0; BAR_seqLow = 0; BAR_payloadBytes = 0; BAR_running = true;
    BAR_ownerRates = createHashMap; BAR_lossReasons=createHashMap;
    call compile preprocessFileLineNumbers "bellum\state-admission.sqf";
    call compile preprocessFileLineNumbers "bellum\native-log.sqf";
    BAR_fnc_emit = {
        // All strings except the fixed record tag are numeric code arrays.
        // Limit payload size below RPT truncation limits; packer checks sequence gaps.
        private _record = _this; private _success=true;
        // Unscheduled critical section: concurrent scheduled emitters must not
        // reuse a sequence number while an event handler interrupts them.
        isNil {
            // Split counter avoids both scientific-format rounding and float increment loss.
            private _number=BAR_seqLow toFixed 0;
            if (BAR_seqHigh>0) then {while {count _number<6} do {_number="0"+_number;}; _number=(BAR_seqHigh toFixed 0)+_number;};
            private _batch = (_record select 0)=="batch";
            private _rows = if (_batch) then {_record select 1} else {[_record]};
            if (count _rows==1 && {((_rows select 0) select 0)=="deliveryCommit"}) exitWith {
                [[(_rows select 0) select 1,(_rows select 0) select 2,(_rows select 0) select 3]] call BAR_fnc_commitLogged;
            };
            private _wireRows=[]; private _fixed=BAR_wireNative;
            // Every motion row passes through the delta encoder: an all-rm batch used to skip it,
            // which left the wire carrying full rows at 145 bytes where a delta costs about 46.
            {
                private _wire=if ((_x select 0) in ["rs","rm"]) then {[_x,_number+":"+(_forEachIndex toFixed 0)] call BAR_fnc_wireRow} else {_x};
                if (!BAR_nativeEnabled && {(_x select 0)=="s"} && {count _x>110} && {(_x select 10) in [-1,-2]}) then {
                    _wire=_x call BAR_fnc_wireShot;
                };
                _wireRows pushBack _wire;
                // A delta row is integers like a motion row, so the native serializer carries it.
                if (!((_wire select 0) in ["rm","rd","rs","ra","rr"])) then {_fixed=false;};
            } forEach _rows;
            private _body="";
            if (_fixed) then {
                // One native serializer invocation for the whole integer packet.
                toFixed 0; _body=str (if (_batch) then {["batch",_wireRows]} else {_wireRows select 0}); toFixed -1;
            } else {
                private _encoded=_wireRows apply {_x call BAR_fnc_wireText};
                _body=if (_batch) then {"[""batch"",["+(_encoded joinString ",")+"]]"} else {_encoded select 0};
            };
            private _s = "["+_number+","+_body+"]";
            if (count _s > (if (BAR_nativeEnabled) then {64000} else {BAR_lineCap})) then {
                call BAR_fnc_wireReset;
                if (BAR_nativeEnabled) then {
                    // Never partially accept a batch and retry its already-written prefix.
                    _success=false;BAR_nativeFault=true;["nativeOversize",1,[count _s]] call BAR_fnc_deliveryNote;
                    if (!BAR_nativeFromWriter) then {_rows call BAR_fnc_queueRows;};
                } else {if (count _rows > 1) then {
                    // Halve instead of falling back to single rows: a split packet is the only
                    // place line density can collapse, and halves keep the frames dense.
                    private _half = round ((count _rows)/2);
                    {if !(["batch",_x] call BAR_fnc_emit) then {_success=false;};} forEach [_rows select [0,_half],_rows select [_half]];
                }
                else {BAR_dropped=BAR_dropped+1; ["oversize",1] call BAR_fnc_lossReason;};
                };
            }
            else {
                private _written=if (BAR_nativeEnabled) then {[_number,_s] call BAR_fnc_nativeWrite} else {diag_log ("BAR1|" + _s);true};
                if (!_written) exitWith {
                    _success=false;call BAR_fnc_wireReset;
                    if (!BAR_nativeFromWriter) then {_rows call BAR_fnc_queueRows;};
                };
                BAR_seqLow=BAR_seqLow+1; if (BAR_seqLow>=1000000) then {BAR_seqLow=0; BAR_seqHigh=BAR_seqHigh+1;}; BAR_seq=BAR_seqHigh*1000000+BAR_seqLow; BAR_payloadBytes = BAR_payloadBytes + 5 + count _s; };
        };
        _success
    };
    BAR_fnc_receive = {
        private _remote=isRemoteExecuted; private _remoteOwner=remoteExecutedOwner; private _sender=if (_remote) then {_remoteOwner} else {clientOwner};
        if (missionNamespace getVariable ["BAR_deliveryTestAudit",false] && {isNil "BAR_entryLogged"}) then {BAR_entryLogged=true; diag_log format ["BELLUM_ENTRY78|remote=%1|owner=%2|sender=%3",_remote,_remoteOwner,_sender];};
        if (!isServer || {!BAR_running}) exitWith {};
        if (count _this==3) exitWith {
            // Arma reports remoteExecutedOwner=0 for headless-client calls.
            // Authenticate those with a server-issued, privately targeted credential.
            if (_remoteOwner==0) then {
                _sender=-1; private _claim=_this select 1;
                if (_claim isEqualType [] && {count _claim==2}) then {
                    _claim params ["_who","_token"];
                    if (_who isEqualType 0 && {_token isEqualType ""} && {_token!=""} && {(BAR_hcCredentials getOrDefault [_who,""])==_token}) then {_sender=_who;};
                };
            };

            [_this select 2,_sender] call BAR_fnc_receiveDelivery;
        };
        params [["_obj", objNull, [objNull]], ["_rows", [], [[]]]];

        if (isNull _obj || {if (isMultiplayer) then {owner _obj != _sender} else {_remote || {!local _obj}}} || {count _rows > 32}) exitWith {["legacyOwnershipOrEnvelope",count _rows,[_sender,netId _obj,count _rows]] call BAR_fnc_deliveryNote;};
        private _id = _obj getVariable ["BAR_id", -1];
        if (_id < 0) exitWith {["legacyMissingEntity",count _rows,[_sender]] call BAR_fnc_deliveryNote;};
        private _rate = BAR_ownerRates getOrDefault [_sender, [diag_tickTime, 0]];
        if (diag_tickTime - (_rate select 0) >= 1) then { _rate = [diag_tickTime, 0]; };
        {
            private _r = _x;
            if (_r isEqualType [] && {count _r > 0} && {(_r select 0) in ["rm","rs"]}) then {
                if (BAR_recordReplayState) then {[_obj,_r,_sender] call BAR_fnc_receiveRich;};
            } else {
            private _valid = _r isEqualType [] && {count _r >= 3} && {(_r select 0) in ["v", "s", "b", "q", "x", "e", "loss", "gt"]};
            if (_valid) then {
                if ((_r select 0) == "gt") then {
                    _valid = count _r == 7 && {(_r select 2) isEqualTo _id};
                    if (_valid) then {
                        {if (!(_x isEqualType 0) || {!finite _x} || {abs _x > 1e10} || {_x != floor _x} || {_x < 0}) then {_valid = false;};} forEach (_r select [1,5]);
                        _valid = _valid && {(_r select 5) in [0,1,2]} && {(_r select 6) isEqualType []} && {count (_r select 6) <= 128};
                        if (_valid) then {{if (!(_x isEqualType 0) || {_x != floor _x} || {_x < 32} || {_x > 126}) then {_valid = false;};} forEach (_r select 6);};
                    };
                } else {
                    private _len = switch (_r select 0) do { case "v": {6}; case "b": {count _r}; case "q": {count _r}; case "s": {if ([_r] call BAR_fnc_validShot) then {count _r} else {-1}}; case "x": {9}; case "e": {9}; case "loss": {4}; default {8}; };
                    _valid = count _r == _len && {(_r select 2) isEqualTo _id};
                    if ((_r select 0) == "q") then {_valid = _valid && {count _r in [6,8]};};
                    if ((_r select 0) == "b") then {_valid = _valid && {count _r in [8,9]} && {count _r == 8 || {(_r select 8) in [0,1,2,3] || {(_r select 8)>=32 && {(_r select 8)<2147483647} && {floor (((_r select 8)-32)/256)==_sender}}}};};
                    { if (!(_x isEqualType 0) || {!finite _x} || {abs _x > 1e10}) then { _valid = false; }; } forEach (_r select [1]);
                };
            };
            if (!_valid) then {["legacyInvalidRow",1,[_sender,_id]] call BAR_fnc_deliveryNote;};
            if (_valid && {abs ((_r select 1) - (call BAR_fnc_ms)) >= 5000}) then {["legacyAgeRejected",1,[_sender,_id,call BAR_fnc_ms,_r select 1]] call BAR_fnc_deliveryNote;};
            if (_valid && {abs ((_r select 1) - (call BAR_fnc_ms)) < 5000}) then {
                if (!isRemoteExecuted || {(_rate select 1) < 2400}) then {
                    if ((_r select 0) == "loss") then { ["ownerLoss", _r select 1, _sender, _r select 3] call BAR_fnc_emit; }
                    else { _r call BAR_fnc_queue; };
                }
                else { BAR_dropped = BAR_dropped + 1; ["legacyRate",1] call BAR_fnc_lossReason; ["legacyRate",1,[_sender,_id,_r select 0]] call BAR_fnc_deliveryNote; };
                _rate set [1, (_rate select 1) + 1];
            };
            };
        } forEach _rows;
        BAR_ownerRates set [_sender, _rate];
    };
    ["session", 2, toArray worldName, missionName call BAR_fnc_codes,
        round worldSize, systemTimeUTC, BAR_interval, BAR_traceProjectiles] call BAR_fnc_emit;
    // Startup diagnostics stay outside the replay packet stream.
    // Engine facts only. A mod-presence probe would tie the recorder to a mod list.
    diag_log format ["DREWSKI_CAPTURE_CAPS|v2|game=%1|build=%2|tickMs=%3|writer=%4",
        productVersion select 2, productVersion select 3, round (BAR_replayInterval*1000),
        if (BAR_nativeEnabled) then {"native"} else {"rpt"}];
    // One line always states whether the engine can report a thrown or
    // script-created projectile, so a quiet capture is never mistaken for a
    // complete one.
    [BAR_engineFacts] call BAR_fnc_engineLog;
    // Static mission scenery snapshot, separate from actor capture.
    if (missionNamespace getVariable ["BAR_recordMissionObjects",true]) then {
        private _objects = (allMissionObjects "All") arrayIntersect (allMissionObjects "All");
        {_objects pushBackUnique _x;} forEach (allSimpleObjects []);
        private _count = 0;
        {
            private _o = _x;
            if (!isNull _o && {!(_o isKindOf "AllVehicles")} && {!(_o isKindOf "Logic")} && {!(_o isKindOf "EmptyDetector")} && {!isObjectHidden _o}) then {
                private _model = (getModelInfo _o) param [1,""];
                if (_model != "" && {count _model <= 256} && {count typeOf _o <= 256}) then {
                    ["missionObject",toArray (typeOf _o),toArray _model,isSimpleObject _o,getPosWorld _o,vectorDir _o,vectorUp _o,getObjectScale _o] call BAR_fnc_emit;
                    _count = _count + 1;
                };
            };
        } forEach _objects;
        diag_log format ["DREWSKI_MISSION_OBJECTS|captured=%1",_count];
    };
    // Hidden terrain is a separate startup survey, independent of browser export.
    if (missionNamespace getVariable ["BAR_recordHiddenTerrain",true]) then {
        [] spawn {
            // Allow Eden modules to finish applying their initial hide state.
            sleep 2;
            private _started = diag_tickTime;
            private _tile = 500;
            private _side = ceil (worldSize / _tile);
            private _tilesDone = 0;
            private _count = 0;
            private _failed = 0;
            for "_ix" from 0 to (_side - 1) do {
                if (!BAR_running) exitWith {};
                for "_iy" from 0 to (_side - 1) do {
                    if (!BAR_running) exitWith {};
                    private _center = [(_ix + 0.5)*_tile,(_iy + 0.5)*_tile,0];
                    {
                        private _o = _x;
                        if (isObjectHidden _o) then {
                            private _pos = getPosWorld _o;
                            if (floor ((_pos select 0)/_tile) == _ix && {floor ((_pos select 1)/_tile) == _iy}) then {
                                private _model = (getModelInfo _o) param [1,""];
                                if (_model != "") then {
                                    // Reserved class marker in the existing static object record format.
                                    if (["missionObject",toArray "#hiddenTerrain",toArray _model,false,_pos,vectorDir _o,vectorUp _o,1] call BAR_fnc_emit) then {_count = _count + 1;} else {_failed = _failed + 1;};
                                } else {_failed = _failed + 1;};
                            };
                        };
                    } forEach (nearestTerrainObjects [_center,[],_tile*0.72,false,true]);
                    _tilesDone = _tilesDone + 1;
                    sleep 0.001;
                };
            };
            diag_log format ["DREWSKI_HIDDEN_TERRAIN|captured=%1|failed=%2|complete=%3|tiles=%4/%5|elapsedSeconds=%6",_count,_failed,_tilesDone == _side*_side,_tilesDone,_side*_side,(diag_tickTime - _started) toFixed 2];
        };
    };
    // Keep discovery off the frame path. Only materialize channels with a non-default value.
    if (missionNamespace getVariable ["BAR_recordBuildingStates",true]) then {
        BAR_doorsPlaced=[]; BAR_doorsNearby=[]; BAR_doorsHot=[];
        BAR_doorsIndex=[0,0,0]; BAR_doorsNextId=0;
        BAR_fnc_checkDoors={
            params ["_entry","_ms","_hot"];
            _entry params ["_o","_terrain","_names","_last","_id","_previous","_until"];
            if (isNull _o || {isObjectHidden _o}) exitWith {};
            if (!_hot && {_until>_ms}) exitWith {};
            {
                private _value=_o animationPhase _x;
                private _old=_last select _forEachIndex;
                if (abs (_value-_old)>=0.005) then {
                    if (_id<0) then {
                        _id=BAR_doorsNextId;
                        if (["buildingDef",_id,_terrain,toArray ((getModelInfo _o) select 1),getPosWorld _o] call BAR_fnc_emit) then {
                            _entry set [4,_id]; BAR_doorsNextId=_id+1;
                        } else {_id=-1};
                    };
                    if (_id>=0) then {
                        private _started=_entry select 7;
                        private _first=!(_started select _forEachIndex);
                        if (_first && {_previous>=0}) then {
                            ["buildingState",_previous,_id,toArray _x,0] call BAR_fnc_emit;
                        };
                        private _phase=round (_value*1000)/1000;
                        if (["buildingState",_ms,_id,toArray _x,_phase] call BAR_fnc_emit) then {
                            _last set [_forEachIndex,_phase]; _started set [_forEachIndex,true];
                            if (!_hot && {_until<=_ms}) then {BAR_doorsHot pushBack _entry};
                            _until=_ms+12000; _entry set [6,_until];
                        };
                    };
                };
            } forEach _names;
            _entry set [5,_ms];
        };
        BAR_doorsEH=addMissionEventHandler ["EachFrame",{
            if (!BAR_running || {missionNamespace getVariable ["BAR_sessionEnded",false]}) exitWith {};
            private _ms=call BAR_fnc_ms;
            private _budget=diag_tickTime+0.0015;
            {
                private _list=_x; private _lane=_forEachIndex;
                private _n=count _list;
                private _i=(BAR_doorsIndex select _lane) min (_n-1);
                if (_n>0) then {
                    for "_k" from 1 to (_n min ([48,75,70] select _lane)) do {
                        private _item=_list select _i;
                        if (_lane==0 && {(_item select 6)<=_ms}) then {_list deleteAt _i;_n=_n-1} else {
                            [_item,_ms,_lane==0] call BAR_fnc_checkDoors; _i=_i+1;
                        };
                        if (_i>=_n) then {_i=0};
                        if (_n==0 || {_k mod 8==0 && {diag_tickTime>_budget}}) exitWith {};
                    };
                    BAR_doorsIndex set [_lane,_i];
                };
            } forEach [BAR_doorsHot,BAR_doorsPlaced,BAR_doorsNearby];
        }];
        BAR_doorsWorker=[] spawn {
            private _seen=createHashMap; private _models=createHashMap;
            private _register={
                params ["_o","_terrain","_list"];
                if (isNull _o || {isSimpleObject _o} || {isObjectHidden _o}) exitWith {};
                private _model=(getModelInfo _o) param [1,""];
                if (_model=="" || {count _model>256}) exitWith {};
                private _names=_models get _model;
                if (isNil "_names") then {
                    _names=(animationNames _o) select {private _n=toLower _x; (["door","gate","shutter","hatch"] findIf {_n find _x>=0})>=0};
                    _models set [_model,_names];
                };
                if (count _names==0) exitWith {};
                private _key=str [_terrain,_model,getPosWorld _o];
                private _entry=_seen get _key;
                if (isNil "_entry") then {
                    _entry=[_o,_terrain,_names,_names apply {0},-1,-1,-1,_names apply {false}];
                    _seen set [_key,_entry];
                };
                _list pushBack _entry;
            };
            {if (!(_x isKindOf "AllVehicles")) then {[_x,false,BAR_doorsPlaced] call _register}} forEach (allMissionObjects "All");
            while {BAR_running} do {
                private _tiles=createHashMap; private _active=[]; private _dedup=createHashMap;
                {private _pos=getPosWorld _x;_tiles set [str [floor ((_pos select 0)/125),floor ((_pos select 1)/125)],_pos]} forEach allUnits;
                {
                    {
                        private _key=str _x;
                        if !(_key in _dedup) then {_dedup set [_key,true];[_x,true,_active] call _register};
                    } forEach (nearestTerrainObjects [_y,["HOUSE","BUILDING","WALL","FENCE"],200,false,true]);
                    sleep 0.001;
                } forEach _tiles;
                BAR_doorsNearby=_active;
                sleep 2;
            };
        };
    };
    [] execVM "bellum\server.sqf";
    if (BAR_recordReplayState) then {[] execVM "bellum\replay-server.sqf";};
    if (BAR_browserExport && {BAR_mapReference isEqualType "" && {count BAR_mapReference == 64}}) then {
        ["mapRef", toArray (toLower BAR_mapReference)] call BAR_fnc_emit;
    };
    BAR_surveyStarted = diag_tickTime;
    BAR_surveyFastUntil = BAR_surveyStarted + BAR_surveyFastSeconds;
    // Full throttle persists until completion. Timed background mode remains optional.
    BAR_fnc_surveyPause = { if (canSuspend && {!BAR_surveyFullThrottle} && {diag_tickTime >= BAR_surveyFastUntil}) then { sleep 0.02; }; };
    if (BAR_recordTerrain) then { [] execVM "bellum\terrain.sqf"; };
    if (BAR_recordTerrain && {BAR_recordScenery}) then { [] execVM "bellum\scenery.sqf"; };
};
[] spawn {
    waitUntil { sleep 0.1; !isNil "BAR_startTime" };
    [] execVM "bellum\local.sqf";
};

if (hasInterface) then {[] execVM "bellum\status.sqf";};
