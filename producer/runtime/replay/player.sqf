BRP_fnc_readStateBlock = {
    params ["_index","_generation"];
    if (_generation >= 0 && {_generation != BRP_seekGeneration}) then {throw "BRP_SEEK_SUPERSEDED";};
    private _group = floor (_index / 16);
    private _poolState = missionNamespace getVariable ["BRP_blockPool",[-1,[]]];
    if ((_poolState select 0) != _group) then {
        private _pool = parseSimpleArray ([format ["state-blocks\pool%1.sqf",_group]] call BR116_fnc_readPage);
        _poolState = [_group,_pool];
        BRP_blockPool = _poolState;
    };
    private _pool = _poolState select 1;
    private _runs = parseSimpleArray ([format ["state-blocks\%1.sqf",_index]] call BR116_fnc_readPage);
    private _compactSlots=[];
    if (count _runs==3 && {(_runs select 0) isEqualTo 362}) then {
        {
            _x params ["_layout","_count","_columns"];
            private _vectors=[];
            {
                private _column=if (_x isEqualType 0) then {_vectors select _x} else {_x};
                if (count _column>1 && {(_column select 1) isEqualType ""}) then {
                    private _bias=_column select 0;
                    private _planes=[];
                    private _weights=[];
                    private _w=1;
                    for "_digit" from 1 to ((count _column)-1) do {
                        _planes pushBack (toArray (_column select _digit));
                        _weights pushBack _w;
                        _w=_w*57;
                    };
                    private _ones=[]; _ones resize [_count,1];
                    _planes pushBack _ones; _weights pushBack _bias;
                    _column=([_weights] matrixMultiply _planes) select 0;
                };
                if (count _column==1 && {_count>1}) then {_column resize [_count,_column select 0];};
                _vectors pushBack _column;
            } forEach _columns;
            {_compactSlots pushBack [true,_layout,_x];} forEach (matrixTranspose _vectors);
        } forEach (_runs select 1);
        _runs=_runs select 2;
    };

    if (isNil "BRP_channelLayouts") then {BRP_channelLayouts=parseSimpleArray loadFile "replay\state-layouts.sqf";};
    private _result = createHashMap;
    {
        _x params ["_first","_entries"];
        {
            private _entry = if (_x isEqualType 0) then {if (_x<0) then {_compactSlots select (-1-_x)} else {_pool select _x}} else {_x};
            private _value = if (_entry select 0) then {
                [BRP_channelLayouts select (_entry select 1),_entry select 2]
            } else {_entry select 1};
            _result set [_first + _forEachIndex,_value];
        } forEach _entries;
        if (_generation >= 0 && {_generation != BRP_seekGeneration}) then {throw "BRP_SEEK_SUPERSEDED";};
    } forEach _runs;
    _result
};
BRP_fnc_event = {
    params ["_r"];
    private _tag=_r select 0; private _id=_r select 2;
    if (_tag=="sling") exitWith {[_r] call BRP_fnc_sling;};
    if (_tag=="speech") exitWith {[_r] call BRP_fnc_speech;};
    if (_tag=="f") exitWith {if (BRP_playing && {(_r select 3) in ["shot","turretShot","blast","impact"]} && {!BRP_loading || {BRP_streaming && {(_r select 1)>BRP_streamFrom}}}) then {BRP_pendingEffects pushBack _r;};};
    if (_tag == "s" && {_id == -1}) exitWith {[_r select 4] call BRP_fnc_environment;};
    if (_tag == "g") exitWith {[_id] call BRP_fnc_destroyActor; BRP_context deleteAt _id;};
    if (_tag=="m" && {!isNull (BRP_actors getOrDefault [_id,objNull])} && {_id in BRP_context}) exitWith {
        (BRP_context get _id) set [2,_r];
    };
    private _c=BRP_context getOrDefault [_id,[_id,[],[],[-1,-1,-1,-1,-1],-1,false]];
    // Context has six fields: ID, definition, pose, refs, death timestamp, dead.
    switch _tag do {
        case "e": {_c set [1,_r];};
        case "m": {_c set [2,_r];};
        case "k": {if (!(_c select 5)) then {_c set [4,_r select 1];}; _c set [5,true];};
        case "a": {private _dead=!(_r select 3);if (_dead && {!(_c select 5)}) then {_c set [4,_r select 1];};if (!_dead) then {_c set [4,-1];};_c set [5,_dead];};
        case "s": {private _kind=_r select 3; (_c select 3) set [if (_kind>=4) then {_kind-1} else {_kind},_r select 4];};
    };
    BRP_context set [_id,_c];
    // A creation record can arrive before the first usable motion sample.
    if (_tag=="m" && {isNull (BRP_actors getOrDefault [_id,objNull])}) then {
        [_id] call BRP_fnc_createActor;
        if (!isNull (BRP_actors getOrDefault [_id,objNull])) then {
            [_id] call BRP_fnc_loadout; [_id] call BRP_fnc_visual; [_id] call BRP_fnc_seat;
        };
    };
    if (_tag=="k") then {
        private _vehicle=BRP_actors getOrDefault [_id,objNull];
        private _live=BRP_playing && {(!BRP_loading) || {BRP_streaming && {(_r select 1)>(missionNamespace getVariable ["BRP_streamFrom",-1])}}};
        if (!isNull _vehicle && {!(_vehicle isKindOf "CAManBase")} && {_live} && {!(_vehicle getVariable ["BR102_asleep",false])}) then {
            _vehicle setVariable ["BRP_destructionFX",_r param [3,true]];
        };
    };
    if (_tag == "e") then {[_id] call BRP_fnc_createActor;};
    if (_tag == "s" && {(_r select 3)==1}) then {[_id] call BRP_fnc_loadout;};
    // Vehicle channel snapshots do not change face, voice, equipment or seats.
    if (_tag in ["e","k","a"] || {_tag=="s" && {(_r select 3) in [0,4]}}) then {
        private _o=BRP_actors getOrDefault [_id,objNull];
        private _before=_o getVariable ["BRP_animation",""];
        private _gestureBefore=_o getVariable ["BRP_gesture",""];
        [_id] call BRP_fnc_visual; [_id] call BRP_fnc_seat;
        if (!isNull _o && {(_o getVariable ["BRP_animation",""])!=_before}) then {_o setVariable ["BRP_animationStart",_r select 1];};
        if (!isNull _o && {(_o getVariable ["BRP_gesture",""])!=_gestureBefore}) then {_o setVariable ["BRP_gestureStart",_r select 1];};
    };
};
// Pure data preparation: no actor commands, events, animation calls or environment writes.
// The trace index is data preparation, so it lives beside the chunk preparation
// that builds it. The viewer draws it; a headless run only indexes it.
BRP_fnc_buildTraceIndex={
    params ["_events","_paths","_start"];
    private _index=createHashMap;
    private _tracers=createHashMap;
    {
        if ((_x select 0)=="f" && {(_x select 3) in ["shot","turretShot"]} && {count _x>=12}) then {
            private _mag=configFile >> "CfgMagazines" >> (_x select 10);
            private _ammo=configFile >> "CfgAmmo" >> (_x param [12,getText (_mag >> "ammo")]);
            private _every=getNumber (_mag >> "tracersEvery");
            private _key=_x select 4;
            private _seq=parseNumber ((_key splitString ":") param [1,"0"]);
            if (_every>0 && {_seq mod _every==0} && {toLower getText (_ammo >> "simulation")=="shotbullet"}) then {
                private _model=toLower getText (_ammo >> "model");
                private _color=if (_model find "green">=0) then {[0.45,1,0.24,1]} else {if (_model find "red">=0) then {[1,0.25,0.12,1]} else {[1,0.8,0.36,1]}};
                _tracers set [_key,[(_x select 1)+1000*(getNumber (_ammo >> "tracerStartTime") max 0),(_x select 1)+1000*(getNumber (_ammo >> "tracerEndTime") max 0.08),_color]];
            };
        };
    } forEach _events;
    private _add={
        params ["_from","_until","_a","_b","_arc",["_tracer",[]]];
        if (_until<=_from) exitWith {};
        private _tail=if (_arc) then {1000} else {180};
        private _first=floor ((_from max _start)/250);
        private _last=floor (((_until+_tail) min (_start+BRP_interval-1))/250);
        private _speed=(_a vectorDistance _b)*1000/(_until-_from);
        private _fast=if (_arc) then {20} else {600}; private _medium=if (_arc) then {8} else {250};
        private _color=if (_speed>=_fast) then {[0.2,1,0.3,0.95]} else {if (_speed>=_medium) then {[1,0.83,0.1,0.95]} else {[1,0.22,0.15,0.95]}};
        private _line=[_from,_until,[_a] call BRP_fnc_worldPosition,[_b] call BRP_fnc_worldPosition,_arc,_tail,_color,_tracer];
        for "_slot" from _first to _last do {
            private _items=_index getOrDefault [_slot,[]];
            _items pushBack _line; _index set [_slot,_items];
        };
    };
    {
        if ((_x select 0)=="f" && {(_x select 3)=="flight"}) then {
            [_x select 5,_x select 6,_x select 7,_x select 8,false,_tracers getOrDefault [_x select 4,[]]] call _add;
        };
    } forEach _events;
    {
        private _points=_x select 6;
        for "_i" from 1 to (count _points-1) do {
            private _a=_points select (_i-1); private _b=_points select _i;
            [_a select 0,_b select 0,_a select 1,_b select 1,true] call _add;
        };
    } forEach _paths;
    _index
};
BRP_fnc_prepareChunk={
    params ["_data","_payloads",["_built",false],["_pretracks",createHashMap],["_other",[]]];
    _data params ["_start","_baseline","_environment","_events","_ahead"];
    private _context=createHashMap;private _tracks=_pretracks;private _vehicleTracks=createHashMap;private _clipTracks=createHashMap;
    private _payload={params ["_ref"];_payloads getOrDefault [_ref,[]]};
        {
            _x params ["_id","_def","_pose","_refs","_dead",["_deadSince",-1]];
            if (_dead && {_deadSince<0}) then {_deadSince=_start-30001;};
            _context set [_id,[_id,_def,_pose,_refs,_deadSince,_dead]];
            if (!_built && {count _pose>0}) then {_tracks set [_id,[[_pose],0]];};
            private _vehicleRef=_refs param [4,-1];
            if (_vehicleRef>=0) then {_vehicleTracks set [_id,[[[_start,[_vehicleRef] call _payload]],0]];};
        } forEach _baseline;
        private _stateAndEffects=if (_built) then {_other} else {_events};
        // Associate sampled phases with their animation/gesture names before rendering.
        {
            private _v=[(_y select 3) select 0] call _payload;
            _clipTracks set [_x,[[-1e12,_v param [4,""],_v param [24,""]]]];
        } forEach _context;
        {
            if ((_x select 0)=="s" && {(_x select 3)==0}) then {
                private _v=[_x select 4] call _payload;
                private _track=_clipTracks getOrDefault [_x select 2,[]];
                _track pushBack [_x select 1,_v param [4,""],_v param [24,""]];
                _clipTracks set [_x select 2,_track];
            };
        } forEach _stateAndEffects;
        {
            if ((_x select 0)=="m") then {
                private _track=_tracks getOrDefault [_x select 2,[[],0]];
                (_track select 0) pushBack _x; _tracks set [_x select 2,_track];
            };
        } forEach (if (_built) then {[]} else {_events+_ahead});
        {
            if ((_x select 0)=="s" && {(_x select 3)==5}) then {
                private _track=_vehicleTracks getOrDefault [_x select 2,[[],0]];
                (_track select 0) pushBack [_x select 1,[_x select 4] call _payload];
                _vehicleTracks set [_x select 2,_track];
            };
        } forEach _stateAndEffects;

    private _paths=_stateAndEffects select {(_x select 0)=="f" && {(_x select 3)=="path"}};
    private _buckets=[_stateAndEffects,_paths,_start] call BRP_fnc_buildTraceIndex;
    private _bursts=createHashMap;
    {
        if ((_x select 0)=="f" && {(_x select 3)=="turretShot"} && {vectorMagnitude (_x select 6)>1}) then {
            private _id=_x select 2;
            private _list=_bursts getOrDefault [_id,[]];
            _list pushBack [_x select 1,_x param [7,""],vectorNormalized (_x select 6)];
            _bursts set [_id,_list];
        };
    } forEach _stateAndEffects;
    private _missiles=[_stateAndEffects] call BRP_fnc_buildMissiles;
    [_context,_tracks,_vehicleTracks,_clipTracks,_paths,_buckets,_bursts,_missiles]
};
BRP_fnc_decodeChunk={
    params ["_data"];
    if ((_data param [0,0]) isEqualTo "BC82") then {
        private _vectors=_data select 1;_data=_data select 2;
        private _rows=((_data select 1) apply {_x select 2})+((_data select 3) select {(_x select 0) in ["m","l"]})+(_data select 4);
        {private _row=_x;for "_i" from 3 to (count _row-1) do {private _v=_row select _i;if (_v isEqualType 0) then {_row set [_i,_vectors select _v];};};} forEach _rows;
    };
    _data
};
BRP_fnc_readChunk = {
    params ["_index",["_generation",-1]];
    // The loader prepares every index once. A cached index is handed out with
    // fresh cursors, which is the state a fresh read produces.
    private _indexes=missionNamespace getVariable ["BRP_chunkIndexes",createHashMap];
    private _cached=_indexes getOrDefault [_index,[]];
    if (count _cached==3) exitWith {
        {_y set [1,0];} forEach ((_cached select 2) select 1);
        {_y set [1,0];} forEach ((_cached select 2) select 2);
        _cached
    };
    if (!isNil "BR117_fnc_loadMoves") then {
        private _g=floor (_index/16); [_g] call BR117_fnc_loadMoves;
        {if(abs(_x-_g)>1) then {BR117_pages deleteAt _x;};} forEach keys BR117_pages;
    };
    if (isNil "BRP_statePages") then {BRP_statePages=createHashMap;BRP_statePageBytes=0;};
    private _packet=parseSimpleArray ([format ["chunks\%1.sqf",_index]] call BR116_fnc_readPage);
        _packet=[_packet,false] call DRM362_fnc_expandTracks;
    private _built=(_packet select 0) isEqualTo "BT83";
    private _pretracks=createHashMap;
    private _other=[];
    private _data=if (_built) then {
        _packet params ["_schema","_vectors","_start","_baseline","_env","_count","_ordered","_groups","_ahead"];
        private _events=[]; _events resize _count;
        {private _pose=_x select 2; if (count _pose>0) then {_pretracks set [_x select 0,[[_pose],0]];};} forEach _baseline;
        {_events set [_x select 0,_x select 1]; _other pushBack (_x select 1);} forEach _ordered;
        {
            _x params ["_id","_runs"];
            private _track=_pretracks getOrDefault [_id,[[],0]];
            private _poses=_track select 0;
            {
                _x params ["_template","_columns","_samples"];
                for "_c" from 3 to (count _template-1) do {
                    private _value=_template select _c;
                    if (_value isEqualType 0) then {_template set [_c,_vectors select _value];};
                };
                {
                    private _sample=_x;
                    private _pose=_template select [0];
                    _pose set [1,_start+(_sample select 1)];
                    {
                        private _value=_sample select (_forEachIndex+2);
                        _pose set [_x,if (_value isEqualType 0) then {_vectors select _value} else {_value}];
                    } forEach _columns;
                    _poses pushBack _pose; _events set [_sample select 0,_pose];
                } forEach _samples;
            } forEach _runs;
            _pretracks set [_id,_track];
        } forEach _groups;
        {if ((_x select 0)=="m") then {private _id=_x select 2;private _track=_pretracks getOrDefault [_id,[[],0]];(_track select 0) pushBack _x;_pretracks set [_id,_track];};} forEach _ahead;
        [_start,_baseline,_env,_events,_ahead]
    } else {[_packet] call BRP_fnc_decodeChunk};
    if (count _data!=5) then {throw "Missing or invalid chunk";};
    _data params ["_start","_baseline","_environment","_events","_ahead"];
    private _payloads=[_index,_generation] call BRP_fnc_readStateBlock;
    private _prepared=[_data,_payloads,_built,_pretracks,_other] call BRP_fnc_prepareChunk;
    [_data,_payloads,_prepared]
};
// Keep the current checkpoint for repeated local scrubs. Its baseline context stays
// pristine. Only per-actor cursors in the shared track wrappers are mutable.
// Share an in-progress background read when playback reaches its checkpoint.
// Completed checkpoints remain under the existing playback cache's ownership.
BR362_prefetchJob=[];
BR362_fnc_readChunkData=BRP_fnc_readChunk;
BRP_fnc_readChunk={
    params ["_index",["_generation",-1]];
    if (!canSuspend) exitWith {_this call BR362_fnc_readChunkData};
    if (_generation<0) exitWith {
        private _job=[_index,false,[]];
        BR362_prefetchJob=_job;
        try {_job set [2,_this call BR362_fnc_readChunkData]} catch {
            _job set [1,true]; BR362_prefetchJob=[];
            throw _exception;
        };
        _job set [1,true]; BR362_prefetchJob=[];
        _job select 2
    };
    private _job=BR362_prefetchJob;
    if ((_job param [0,-1])==_index) then {
        private _timeout=diag_tickTime+8;
        waitUntil {
            if (_generation!=BRP_seekGeneration) then {throw "BRP_SEEK_SUPERSEDED"};
            (_job select 1) || {diag_tickTime>=_timeout}
        };
        if (_generation!=BRP_seekGeneration) then {throw "BRP_SEEK_SUPERSEDED"};
    };
    if ((_job param [0,-1])==_index && {_job select 1} && {count (_job select 2)==3}) exitWith {_job select 2};
    _this call BR362_fnc_readChunkData
};

BR90_activeChunk=[];
BRP_fnc_loadTime = {
    params ["_time",["_advance",false],["_generation",-1]];
    private _loadStarted=diag_tickTime; private _cancelled=false; private _seekWork=0;
    private _checkSeek={if (_generation>=0 && {_generation!=BRP_seekGeneration}) then {throw "BRP_SEEK_SUPERSEDED";};};
    BRP_environmentPending=[];
    BRP_streamFrom=BRP_time;
    BRP_streaming=_advance; BRP_loading=true; BRP_status="Loading checkpoint";
    if (_advance && {BRP_playing}) then {
        // A display frame can cross a chunk edge before consuming its last few
        // events. Preserve those destruction cues; the next baseline owns state.
        {
            if ((_x select 0)=="f" && {(_x select 3) in ["shot","turretShot","blast","impact"]} && {(_x select 1)>BRP_streamFrom} && {(_x select 1)<=_time}) then {BRP_pendingEffects pushBack _x;};
            if ((_x select 0)=="k" && {(_x select 1)>BRP_streamFrom} && {(_x select 1)<=_time}) then {
                private _vehicle=BRP_actors getOrDefault [_x select 2,objNull];
                if (!isNull _vehicle && {!(_vehicle isKindOf "CAManBase")}) then {_vehicle setVariable ["BRP_destructionFX",_x param [3,true]];};
            };
        } forEach (BRP_events select [BRP_eventIndex]);
    };
    if (!_advance && {BRD_on}) then {BRD_shot=[]; BRD_scout=[]; call BRD_fnc_reset;};
    if (!_advance) then {call BRP_fnc_clearEffects; call BRP_fnc_clearSling; call BRP_fnc_speechStop;};
    try {
        private _target=_time max 0 min BRP_duration;
        private _index=floor (_target/BRP_interval);
        BR102_seekReply=[];
        private _useServer=!_advance && {isMultiplayer} && {!isServer};
        if (_useServer) then {[_generation,_index,_target] remoteExecCall ["BR102_fnc_requestSeek",2];};
        private _reuse=count BR90_activeChunk==2 && {(BR90_activeChunk select 0)==_index};
        private _loaded=if (_reuse) then {BR90_activeChunk select 1} else {if (count BRP_prepared==4 && {(BRP_prepared select 0)==_index}) then {[BRP_prepared select 1,BRP_prepared select 2,BRP_prepared select 3]} else {[_index,_generation] call BRP_fnc_readChunk}};
        call _checkSeek;
        if (count BRP_prepared>0 && {(BRP_prepared select 0)!=_index+1}) then {BRP_prepared=[];};
        BR90_activeChunk=[_index,_loaded];
        _loaded params ["_data","_payloads","_prepared"];
        _data params ["_start","_baseline","_environment","_events","_ahead"];
        BR92_bursts=_prepared select 6; BRP_fxPaths=_prepared select 4; BRP_traceBuckets=_prepared select 5;
        private _missileIndex=_prepared param [7,[]];
        BRP_missilePaths=_missileIndex param [0,createHashMap]; BRP_missileBuckets=_missileIndex param [1,createHashMap];
        private _oldContext=BRP_context;
        // Keep existing models until the destination context is fully reduced.
        BRP_payloads=_payloads; BRP_context=createHashMap;
        {
            _y params ["_id","_def","_pose","_refs","_deathTime","_dead"];
            BRP_context set [_id,[_id,_def,_pose,+_refs,_deathTime,_dead]];
        } forEach (_prepared select 0);
        if (_reuse) then {
            {{_y set [1,0];} forEach _x;} forEach [_prepared select 1,_prepared select 2];
        };
        BR90_clipCache=createHashMap;
        BRP_tracks=_prepared select 1; BRP_vehicleTracks=_prepared select 2; BRP_clipTracks=_prepared select 3;
        if (_advance) then {{if (isNil {BRP_context get _x}) then {[_x] call BRP_fnc_destroyActor;};} forEach keys BRP_actors;};
        [_environment] call BRP_fnc_environment;
        BRP_events=_events; BRP_eventIndex=0; BRP_time=_target; BRP_chunk=_index;
        private _yieldAt=diag_tickTime+0.003;
        if (!_advance) then {
            // Local data is always available, including when a server is busy or RPCs are disabled.
            if (_useServer && {BR102_seekReply isEqualTo []} && {_target>_start}) then {
                private _deadline=diag_tickTime+0.15;
                waitUntil {uiSleep 0.01; BR102_seekReply isNotEqualTo [] || {diag_tickTime>=_deadline} || {_generation!=BRP_seekGeneration}};
                call _checkSeek;
            };
            private _reply=BR102_seekReply;
            if (count _reply==5 && {(_reply select 0)==_generation} && {(_reply select 1)==_index} && {(_reply select 2)==_target} && {(_reply select 3)<=count _events}) then {
                {[_events select _x] call BR102_fnc_reduceSeek;} forEach (_reply select 4);
                BRP_eventIndex=_reply select 3;
                diag_log format ["Drewski Replay Mod dedicated seek applied %1 of %2 events",count (_reply select 4),BRP_eventIndex];
            } else {
                while {BRP_eventIndex<count _events && {((_events select BRP_eventIndex) select 1)<=_target}} do {
                    [_events select BRP_eventIndex] call BR102_fnc_reduceSeek; BRP_eventIndex=BRP_eventIndex+1;
                    if (BRP_eventIndex mod 64==0 && {diag_tickTime>=_yieldAt}) then {call _checkSeek; sleep 0.001; _yieldAt=diag_tickTime+0.003;};
                };
            };
        };
        call _checkSeek;
        if (!_advance) then {
            {
                private _id=_x;
                private _old=_oldContext getOrDefault [_id,[]];
                private _new=BRP_context getOrDefault [_id,[]];
                if (count _new!=6 || {count (_new select 1)==0} || {count (_new select 2)==0} || {count _old==6 && {((_old select 1) param [3,""])!=((_new select 1) param [3,""])}}) then {
                    [_id] call BRP_fnc_destroyActor;
                } else {
                    private _o=BRP_actors get _id;
                    if (!isNil "BRV41_fnc_removeFall") then {[_id] call BRV41_fnc_removeFall;};
                    [_o] call BRP_fnc_restoreMagazine;
                    _o setVariable ["BRP_loadoutKey",[]];
                    _o setVariable ["BRV41_fallStamp",-1];
                    _o setVariable ["BRP_poseTime",-1];
                    _o setVariable ["BRP_vehicleFilterState",[]];
                    _o setVariable ["BRP_vehicleCurve",[]];
                    _o setVariable ["BR102_proxy",nil];
                    _o setVariable ["BRP_powerNext",-1];
                    _o setVariable ["BRP_weaponRequest",["",-1]];
                    _o setVariable ["BRP_destructionFX",false];
                };
            } forEach (keys BRP_actors);
            BR90_labelsDue=-1;
        };
        // Vehicles first, then people; seat restoration is deferred until all exist.
        {
            private _wantMan=_x;
            {private _def=_y select 1; if (count _def>0 && {((_def select 5)==0) isEqualTo _wantMan}) then {[_x] call BRP_fnc_createActor; _seekWork=_seekWork+1; if (!_advance && {_seekWork mod 20==0}) then {sleep 0.001; call _checkSeek;};};} forEach BRP_context;
        } forEach [false,true];
        if (_advance) then {
        while {BRP_eventIndex<count BRP_events && {((BRP_events select BRP_eventIndex) select 1)<=_target}} do {
            [BRP_events select BRP_eventIndex] call BRP_fnc_event; BRP_eventIndex=BRP_eventIndex+1;
            if (BRP_eventIndex mod 32==0 && {diag_tickTime>=_yieldAt}) then {
                call _checkSeek; sleep 0.001; call _checkSeek; _yieldAt=diag_tickTime+0.003;
            };
        };
        };
        {
            private _old=_oldContext getOrDefault [_x,[]]; private _current=BRP_context get _x;
            private _equipmentChanged=!_advance || {count _old==0} || {((_old select 3) select 1)!=((_current select 3) select 1)};
            private _visualChanged=_equipmentChanged || {((_old select 3) isNotEqualTo (_current select 3))} || {(_old select 5)!=(_current select 5)};
            if (_equipmentChanged) then {[_x] call BRP_fnc_loadout;};
            if (_visualChanged) then {[_x] call BRP_fnc_visual;};
            if (!_advance) then {
                private _o=_y;private _previous=["",""];
                {
                    _x params ["_at","_body","_gesture"];
                    if (_at>_target) exitWith {};
                    if (_body!=(_previous select 0)) then {_o setVariable ["BRP_animationStart",_at max _start];};
                    if (_gesture!=(_previous select 1)) then {_o setVariable ["BRP_gestureStart",_at max _start];};
                    _previous=[_body,_gesture];
                } forEach (BRP_clipTracks getOrDefault [_x,[]]);
            };
            _seekWork=_seekWork+1; if (!_advance && {_seekWork mod 20==0}) then {sleep 0.001; call _checkSeek;};
        } forEach BRP_actors;
        call _checkSeek;
        // Vacate changed roles before assigning seats. Hash map order is not seat order.
        if (!_advance) then {
            {
                private _o=_y;
                if (_o isKindOf "CAManBase" && {!isNull objectParent _o}) then {
                    private _c=BRP_context get _x;
                    private _v=[(_c select 3) select 0] call BRP_fnc_payload;
                    private _key=if (count _v<23) then {""} else {str [_v select 10,_v select 11,_v param [23,-1]]};
                    if (_key=="" || {_key!=(_o getVariable ["BRP_seat",""])} || {objectParent _o!=(BRP_actors getOrDefault [_v select 10,objNull])}) then {
                        [_o] call BRP_fnc_releasePowerDriver;
                        [_o] call BRP_fnc_releaseTurretPose;
                        unassignVehicle _o; moveOut _o;
                        _o setVariable ["BRP_seat",""];
                    };
                };
            } forEach BRP_actors;
        };
        {[_x] call BRP_fnc_seat;} forEach BRP_actors;
        [!_advance] call BRP_fnc_applyEnvironment;
        call _checkSeek;
        if (_advance) then {BRP_loading=false;};
        BR102_due=-1;
        if (!_advance && {!isNil "BRV4_lastTime"}) then {BRV4_lastTime=-1;};
        call BRP_fnc_renderActors;
        if (!_advance && {count _oldContext==0}) then {
            private _subject=BRP_actors getOrDefault [BRP_selected,objNull];
            if (!isNull _subject) then {
                private _until=diag_tickTime+0.6; private _frame=diag_frameNo; private _last=-1;
                waitUntil {call _checkSeek; if (_last!=diag_frameNo) then {_last=diag_frameNo;5 preloadObject _subject;call BRP_fnc_renderActors;};
                    uiSleep 0.001; (diag_tickTime>=_until && {diag_frameNo-_frame>=8}) || {diag_tickTime>=_until+1.4}};
            };
        };
        if (!_advance) then {diag_log format ["Drewski Replay Mod seek chunk=%1 reused=%2 events=%3 totalMs=%4",_index,_reuse,BRP_eventIndex,round ((diag_tickTime-_loadStarted)*1000)];};
        BRP_status=if (count BRP_missing>0) then {format ["Missing %1 assets — placeholders shown",count BRP_missing]} else {"Replay ready"};
    } catch {
        if (_exception=="BRP_SEEK_SUPERSEDED") then {_cancelled=true;} else {
        [false,format ["Replay error: %1",_exception]] call BRP_fnc_pause;
        diag_log ("Drewski Replay Mod: "+BRP_status);
        };
    };
    if (!_cancelled && {_generation==BRP_seekGeneration}) then {BRP_seekTarget=-1;};
    BRP_loading=_cancelled; BRP_streaming=false;
};
