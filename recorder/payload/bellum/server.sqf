private _known = createHashMap;
private _nextId = 0;
private _lastStats = diag_tickTime;
private _lastStatus = -100;
BAR_writerActive=true;
// Dedicated unscheduled writer slice: do not compete with scheduled capture loops.
// Stop checking the budget only inside one bounded packet; it can overrun by that packet.
BAR_writerFrames=0; BAR_writerTotalMS=0; BAR_writerMaxMS=0; BAR_writerRows=0;
BAR_writerEH=addMissionEventHandler ["EachFrame", {
    if (!BAR_writerActive || {!BAR_running}) exitWith {};
    call BAR_fnc_nativePoll;
    private _start=diag_tickTime; private _written=0; private _blocked=BAR_nativeFault;BAR_nativeFromWriter=true;
    private _budget=if (count BAR_queue>4000) then {8} else {4};
    // A line is only worth writing when it is nearly full. The queue is drained every
    // frame otherwise, so a threshold alone never binds and lines stay about 300 bytes.
    // Hold until the head row is BAR_batchAge old, then write what has accumulated.
    private _head=if (count BAR_queue>0) then {BAR_queue select 0} else {[]};
    // Delivery commits write at once so an owner is acknowledged without waiting;
    // everything else waits for the hold window measured from queue arrival.
    private _due=false;
    if (count _head>2) then {
        if ((_head select 0)=="deliveryCommit") then {_due=true} else {_due=(diag_tickTime-BAR_queueHeadAt)*1000>=BAR_batchAge;};
    };
    while {_due && {count BAR_queue>0} && {!_blocked} && {_written<512} && {(diag_tickTime-_start)*1000<_budget}} do {
        private _batch=[]; private _commits=[]; private _chars=30; private _n=0; private _stop=false;
        while {_n<count BAR_queue && {_n<64} && {!_stop}} do {
            private _row=BAR_queue select _n; private _tag=_row select 0;
            if (_tag=="deliveryCommit") then {_commits pushBack (_row select [1]);_n=_n+1;} else {
                // Cheap size estimates; emit still measures the exact final text and splits oversized packets.
                private _size=if (_tag=="rm") then {56} else {
                    if (_tag=="rs") then {128+4*count (_row select 8)} else {count str _row}
                };
                // Fill to the packet cap less the wrapper and quote allowance; emit still
                // measures the exact text and splits an oversize packet in halves.
                if (_chars+_size>(if (BAR_nativeEnabled) then {30000} else {BAR_lineCap-150}) && {count _batch>0}) then {_stop=true;} else {
                    _batch pushBack _row;_chars=_chars+_size+1;_n=_n+1;
                };
            };
        };
        if (_n>0) then {
            private _ok=true;
            if (count _batch>0) then {_ok=["batch",_batch] call BAR_fnc_emit;};
            if (_ok) then {_commits call BAR_fnc_commitLogged;BAR_queue deleteRange [0,_n];_written=_written+_n;} else {_blocked=true;};
        };
    };
    BAR_nativeFromWriter=false;
    private _ms=(diag_tickTime-_start)*1000;
    BAR_writerFrames=BAR_writerFrames+1; BAR_writerTotalMS=BAR_writerTotalMS+_ms;
    BAR_writerMaxMS=BAR_writerMaxMS max _ms; BAR_writerRows=BAR_writerRows+_written;
}];
BAR_fnc_finishSession = {
    // Both SP mission endings and dedicated MP teardown can reach this function.
    // Emit exactly one completion marker even if both engine events fire.
    if (missionNamespace getVariable ["BAR_sessionEnded",false]) exitWith {};
    if (!isNil "BAR_doorsEH") then {removeMissionEventHandler ["EachFrame",BAR_doorsEH];terminate BAR_doorsWorker};
    BAR_nativeFinalizing=true;
    BAR_sessionEnded = true; BAR_writerActive=false; removeMissionEventHandler ["EachFrame",BAR_writerEH]; BAR_accepting=false; publicVariable "BAR_accepting";
    BAR_ownerSenderActive=false;
    if (!isNil "BAR_ownerSenderEH") then {removeMissionEventHandler ["EachFrame",BAR_ownerSenderEH];};
    // Flush accepted server rows, then the server-owned sender tail while ownership
    // validation still runs. Remote clients require delivery before mission teardown.
    private _drain = {
        private _tail=BAR_queue; BAR_queue=[];
        {_x call BAR_fnc_emit;} forEach _tail;
    };
    call _drain;
    private _pending=BAR_richQueue; BAR_richQueue=[]; BAR_richQueuedRows=0;
    {
        _x params ["_object","_rows","_offset"];
        for "_i" from _offset to (count _rows-1) step 32 do {
            if (!isNull _object && {local _object}) then {[_object,_rows select [_i,32]] call BAR_fnc_receive;}
            else {private _lost=32 min (count _rows-_i); BAR_dropped=BAR_dropped+_lost; ["shutdownOwnership",_lost] call BAR_fnc_lossReason;};
            call _drain;
        };
    } forEach _pending;
    isNil {BAR_running=false; call _drain;};
    // Pending lease retries cannot complete after the recorder has closed.
    {
        private _peer=_y;
        if (count _peer>6) then {
            {["shutdownLease",_y select 1,_peer select 4,-1,_x] call BAR_fnc_rejectedRows} forEach (_peer select 6);
        };
    } forEach BAR_deliveryPeers;
    private _partial=0; {_partial=_partial+count (_y select 3);} forEach BAR_statePending;
    BAR_dropped=BAR_dropped+_partial; ["shutdownPartial",_partial] call BAR_fnc_lossReason;
    {private _h=_y; private _p=BAR_deliveryPeers getOrDefault [_x,[0]];
        ["BELLUM_DELIVERY_END78",[_h select 0,_h select 1,_h select 2,_p select 0,_h select 3,diag_tickTime-(_h select 4)]] call BAR_fnc_deliveryLog;
    } forEach BAR_deliveryOwnerHealth;
    // Capture totals close the round's one summary line. Each counter is read
    // defensively, so a machine that never ran the local payload prints a
    // coherent zero line instead of an error. Claimed counts every projectile
    // the recorder took, so a shot captured on the fired path is included.
    diag_log format ["BELLUM_RECORDER_HEALTH|END|loss=%1|projectiles=seen:%2,claimed:%3,rejected:%4,deduped:%5|localDropped:%6",
        BAR_lossReasons,
        missionNamespace getVariable ["BAR_createdSeen",0],
        missionNamespace getVariable ["BAR_shotId",0],
        missionNamespace getVariable ["BAR_createdRejects",0],
        missionNamespace getVariable ["BAR_createdDuplicates",0],
        missionNamespace getVariable ["BAR_localDropped",0]];
    if (BAR_nativeEnabled && {count BAR_queue>0}) then {
        private _remaining={(_x select 0)!="deliveryCommit"} count BAR_queue;
        BAR_dropped=BAR_dropped+_remaining;["nativeShutdownUnwritten",_remaining,[]] call BAR_fnc_deliveryNote;
    };
    ["end", call BAR_fnc_ms, BAR_dropped] call BAR_fnc_emit;
    call BAR_fnc_nativeClose;
    BAR_status=[BAR_seq,BAR_payloadBytes,BAR_dropped,serverTime,false]; publicVariable "BAR_status";
};
addMissionEventHandler ["Ended", {call BAR_fnc_finishSession;}];
addMissionEventHandler ["MPEnded", {call BAR_fnc_finishSession;}];
while {BAR_running} do {
    private _cycle = diag_tickTime;
    private _active = 0;
    private _seen = createHashMap;
    // Server sees networked players, AI owned by server/clients/HC, and modded subclasses.
    private _objects = entities [["AllVehicles", "CAManBase"], [], true, false];
    _active = _active + (diag_tickTime - _cycle);
    private _slice = diag_tickTime;
    {
        private _o = _x;
        if (!isNull _o && {_o isKindOf "CAManBase" || {_o isKindOf "AllVehicles"}} && {!(_o isKindOf "Logic")}) then {
            private _net = netId _o;
            // A locally created parachute has no network identity, so netId stays "0:0" on
            // every machine. Give it a stable local key so the recorded parent link resolves.
            // Every other object with netId "0:0" keeps its current behaviour and is skipped.
            // every machine. Key it by object identity so the recorded parent link resolves.
            private _key = if (_net != "0:0") then {_net} else {""};
            if (_key == "" && {_o isKindOf "ParachuteBase"}) then {
                _key = _o getVariable ["BAR_localKey", ""];
                if (_key == "") then {
                    BAR_localKeyNext = (missionNamespace getVariable ["BAR_localKeyNext", 0]) + 1;
                    _key = format ["local:%1", BAR_localKeyNext];
                    _o setVariable ["BAR_localKey", _key];
                };
            };
            if (_key isNotEqualTo "") then {
                _seen set [_key, true];
                private _entry = _known getOrDefault [_key, []];
                if (_entry isEqualTo []) then {
                    private _kind = switch true do {
                        case (_o isKindOf "CAManBase"): {0};
                        case (_o isKindOf "Helicopter"): {2};
                        case (_o isKindOf "Plane"): {3};
                        case (_o isKindOf "Ship"): {4};
                        default {1};
                    };
                    private _id = _nextId; _nextId = _nextId + 1;
                    [_o,_id] call BAR_fnc_deliveryLease;
                    _o setVariable ["BAR_id", _id, true];
                    private _name = if (_kind == 0) then {name _o} else {getText (configFile >> "CfgVehicles" >> typeOf _o >> "displayName")};
                    private _class = typeOf _o;
                    private _entity = ["entity", call BAR_fnc_ms, _id, _kind, ([west,east,independent,civilian] find side _o) + 1,
                        toArray _name, toArray _class, isPlayer _o];
                    // Identity is emitted once per spawn. Allow complete identifiers in the
                    // discovery row while reserving space for the wire sequence envelope.
                    if (count _name > 48 || {count _class > 48}) then {
                        if (count (_entity select 5) > 256 || {count str _entity > 820}) then {
                            _entity set [5,_name call BAR_fnc_codes];
                        };
                        if (count (_entity select 6) > 256 || {count str _entity > 820}) then { _entity set [6,_class call BAR_fnc_codes]; };
                    };
                    _entity call BAR_fnc_emit;
                    if (BAR_recordReplayState) then {
                        // Fragmented identity is authoritative even for oversized display names.
                        ([call BAR_fnc_ms,_id,4,[_class,_name,_net]] call BAR_fnc_richFragments) call BAR_fnc_queueRows;
                    };
                    _entry = [_id, [], -100, [], "", [], -100];
                _known set [_key, _entry];
                };
                private _id = _entry select 0;
                [_o,_id] call BAR_fnc_deliveryLease;
                if (BAR_recordBrowserSnapshots) then {
                private _mount = if (vehicle _o == _o) then {-1} else {(vehicle _o) getVariable ["BAR_id", -1]};
                private _p = _o call BAR_fnc_pos;
                private _state = _p + [round getDir _o, round ((1 - damage _o) * 100), if (alive _o) then {1} else {0}, _mount];
                private _t = call BAR_fnc_ms;
                if (_o isKindOf "CAManBase") then {private _groupName = str group _o;if (_groupName != (_entry select 4)) then {["group",_t,_id,_groupName call BAR_fnc_codes] call BAR_fnc_queue;_entry set [4,_groupName];};};
                if (_o isKindOf "CAManBase" && {!isPlayer _o}) then {
                    private _look = eyeDirection _o;
                    private _angles = [round ((_look select 0) atan2 (_look select 1)),round asin (_look select 2)];
                    if (!(_angles isEqualTo (_entry select 5)) || {diag_tickTime - (_entry select 6) >= 1}) then {
                        (["look",_t,_id] + _angles) call BAR_fnc_queue;
                        _entry set [5,_angles]; _entry set [6,diag_tickTime];
                    };
                };
                if (!(_state isEqualTo (_entry select 1)) || {diag_tickTime - (_entry select 2) >= BAR_heartbeat}) then {
                    // Retain last unchanged point before motion so playback does not drift across a stationary period.
                    private _pending = _entry select 3;
                    if !(_pending isEqualTo []) then { _pending call BAR_fnc_queue; };
                    (["p", _t, _id] + _state) call BAR_fnc_queue;
                    _entry set [1, _state]; _entry set [2, diag_tickTime]; _entry set [3, []];
                } else { _entry set [3, ["p", _t, _id] + _state]; };
                };
            };
        };
        if ((diag_tickTime - _slice) * 1000 >= BAR_budgetMS) then {
            _active = _active + (diag_tickTime - _slice);
            sleep 0.001;
            _slice = diag_tickTime;
        };
    } forEach _objects;
    _active = _active + (diag_tickTime - _slice);
    private _cleanupStart = diag_tickTime;
    {
        if !(_seen getOrDefault [_x, false]) then {
            ["gone", call BAR_fnc_ms, (_known get _x) select 0] call BAR_fnc_emit;
            [(_known get _x) select 0] call BAR_fnc_deliveryRetire;
            _known deleteAt _x;
        };
    } forEach keys _known;
    _active = _active + (diag_tickTime - _cleanupStart);
    if (diag_tickTime - _lastStats >= 10) then {
        // Active processing excludes cooperative sleeps; wall time exposes effective capture cadence.
        ["stats", call BAR_fnc_ms, BAR_dropped, count BAR_queue, round diag_fps,
            round (_active * 1000), round ((diag_tickTime - _cycle) * 1000), count _objects] call BAR_fnc_emit;
        call BAR_fnc_expireStates;
        diag_log format ["BELLUM_RECORDER_HEALTH|%1|queue=%2|staged=%3|loss=%4",call BAR_fnc_ms,count BAR_queue,count BAR_statePending,BAR_lossReasons];
        _lastStats = diag_tickTime;
    };
    // Small receipt for clients/JIP; does not add records to the RPT.
    if (diag_tickTime-_lastStatus>=2) then {
        BAR_status=[BAR_seq,BAR_payloadBytes,BAR_dropped,serverTime,BAR_running]; publicVariable "BAR_status";
        _lastStatus=diag_tickTime;
    };
    sleep ((BAR_interval - (diag_tickTime - _cycle)) max 0.01);
};
