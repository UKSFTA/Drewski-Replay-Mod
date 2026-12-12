// Load-time preparation. Decode every replay page once, prepare every chunk
// index, then warm the assets the replay uses while a loading screen gives the
// scripts a larger frame budget. Every step logs one line and every step yields
// to the loading screen, so no playback frame pays for this work.
if (isNil "BRP_warmup") then {BRP_warmup=true;};
// Compressed bytes held as decoded text. Above the cap the replay reads each
// page on demand, as before, and one log line states the fallback.
BRP_pageCacheCap=8*1024*1024;
// Measured class warm-up takes 7 to 10 s on a dedicated server, so 5 s
// silently truncated it. The deadline now stops the class pass and the log
// names what it did not reach.
BRP_warmBudgetMs=10000;
// Off by default: see the note at the animation pass in BRP_fnc_warmPass.
if (isNil "BRP_warmAnims") then {BRP_warmAnims=false;};
BRP_warmClasses=createHashMap; BRP_warmClips=createHashMap;
BRP_warmSounds=createHashMap; BRP_warmCloudlets=createHashMap;
BRP_chunkIndexes=createHashMap;
BRP_warmScan=0;
BRP_fnc_replayPages={
    private _count=(BRP_manifest select 5) max 1;
    private _names=[];
    for "_i" from 0 to (_count-1) do {
        _names pushBack format ["chunks\%1.sqf",_i];
        if (fileExists format ["replay\state-blocks\%1.sqf",_i]) then {_names pushBack format ["state-blocks\%1.sqf",_i];};
        if ((_i mod 16)==0) then {
            private _pool=floor (_i/16);
            if (fileExists format ["replay\state-blocks\pool%1.sqf",_pool]) then {_names pushBack format ["state-blocks\pool%1.sqf",_pool];};
        };
    };
    for "_g" from 0 to (floor ((_count-1)/16)) do {
        if (fileExists format ["replay\moves\%1.sqf",_g]) then {_names pushBack format ["moves\%1.sqf",_g];};
    };
    _names
};
// Recorded rows name some sounds and cloudlets directly. A bounded walk finds
// them; the class and animation lists come from the prepared chunks instead.
// Recorded file paths are not collected: the sound-file pass is gone, for the
// reason stated at BRP_fnc_warmSounds.
BRP_fnc_noteWarm={
    params ["_text"];
    if (BRP_warmScan>60000) exitWith {};
    BRP_warmScan=BRP_warmScan+1;
    if (count _text<3 || {count _text>48}) exitWith {};
    if (isClass (configFile >> "CfgSounds" >> _text)) exitWith {BRP_warmSounds set [_text,true];};
    if (isClass (configFile >> "CfgCloudlets" >> _text)) then {BRP_warmCloudlets set [_text,true];};
};
BRP_fnc_walkWarm={
    params ["_node",["_depth",0]];
    if (BRP_warmScan>60000) exitWith {};
    if (_node isEqualType "") exitWith {[_node] call BRP_fnc_noteWarm;};
    if (!(_node isEqualType []) || {_depth>4}) exitWith {};
    {[_x,_depth+1] call BRP_fnc_walkWarm;} forEach _node;
};
BRP_fnc_prebuildPages={
    params [["_progress",true]];
    private _started=diag_tickTime;
    BR116_pageCache=createHashMap; BR116_pageCacheBytes=0; BRP_pageCacheEnabled=true;
    private _names=call BRP_fnc_replayPages;
    private _total=count _names max 1; private _done=0;
    {
        private _raw=loadFile ("replay\"+_x);
        if (_raw!="" && {BRP_pageCacheEnabled}) then {
            BR116_pageCacheBytes=BR116_pageCacheBytes+(count _raw);
            if (BR116_pageCacheBytes>BRP_pageCacheCap) then {
                BRP_pageCacheEnabled=false;
                BR116_pageCache=createHashMap; BR116_pageCacheBytes=0;
                diag_log format ["DREWSKI_PAGES|cached=false|capBytes=%1|onDemand=true",BRP_pageCacheCap];
            } else {
                private _text=[_x] call BR116_fnc_readPage;
                BR116_pageCache set [_x,_text];
                [_text] call BRP_fnc_walkWarm;
            };
        };
        _done=_done+1;
        if (_progress && {(_done mod 8)==0}) then {BRP_status=format ["Reading replay %1%%",round (100*_done/_total)];};
    } forEach _names;
    diag_log format ["DREWSKI_PAGES|cached=%1|bytes=%2|pages=%3|ms=%4",BRP_pageCacheEnabled,BR116_pageCacheBytes,_total,round ((diag_tickTime-_started)*1000)];
};
// One prepared chunk index per chunk. The loader keeps them only when the page
// cache is enabled, so a large replay does not hold two copies of the data.
BRP_fnc_collectChunk={
    params ["_prepared"];
    // The prepared context is a HashMap of actor records keyed by actor ID, and
    // forEach over a HashMap yields the keys. Read the records through values.
    {
        private _def=_x select 1;
        if (count _def>3) then {
            private _class=_def select 3;
            if (_class!="" && {isClass (configFile >> "CfgVehicles" >> _class)}) then {
                BRP_warmClasses set [_class,(_def select 5)==0];
            };
        };
    } forEach (values (_prepared select 0));
    {
        private _track=_y;
        {
            if (count _x>=2) then {
                if ((_x select 1)!="") then {BRP_warmClips set [_x select 1,true];};
                if (count _x>=3 && {(_x select 2)!=""}) then {BRP_warmClips set [_x select 2,true];};
            };
        } forEach _track;
    } forEach (_prepared select 3);
};
BRP_fnc_prebuildChunks={
    params [["_progress",true]];
    private _started=diag_tickTime;
    private _count=(BRP_manifest select 5) max 1; private _done=0;
    BRP_chunkIndexes=createHashMap;
    for "_i" from 0 to (_count-1) do {
        try {
            private _loaded=[_i] call BR362_fnc_readChunkData;
            [_loaded select 2] call BRP_fnc_collectChunk;
            if (BRP_pageCacheEnabled) then {BRP_chunkIndexes set [_i,_loaded];};
        } catch {diag_log format ["DREWSKI_PAGES|chunk=%1|error=%2",_i,_exception];};
        _done=_done+1;
        if (_progress && {(_done mod 8)==0}) then {BRP_status=format ["Preparing replay %1%%",round (100*_done/_count)];};
        if ((_done mod 4)==0) then {sleep 0;};
    };
    diag_log format ["DREWSKI_PAGES|indexes=%1|retained=%2|chunks=%3|ms=%4",count BRP_chunkIndexes,BRP_pageCacheEnabled,_count,round ((diag_tickTime-_started)*1000)];
};
BRP_fnc_collectCloudlets={
    {
        private _table=configFile >> _x;
        if (isClass _table) then {
            for "_i" from 0 to ((count _table)-1) do {
                private _type=getText ((_table select _i) >> "type");
                if (_type!="" && {isClass (configFile >> "CfgCloudlets" >> _type)}) then {BRP_warmCloudlets set [_type,true];};
            };
        };
    } forEach ["CfgDustEffectsCar","CfgDustEffectsTank","CfgDustEffects"];
    ["RocketBacksmokeRPG","RocketBacksmokeNLAW"] apply {if (isClass (configFile >> "CfgCloudlets" >> _x)) then {BRP_warmCloudlets set [_x,true];};};
};
// Creating the instance is the warm-up: the cache belongs to the class and the
// next creation costs 1 to 2 ms. preloadObject is not called because the
// measurement found it cost 0 ms in 12 of 12 calls and never reduced the next
// creation time, and because it can only run after a creation has filled the
// cache anyway.
// Returns the number warmed and the class names the deadline did not reach.
BRP_fnc_warmClasses={
    params ["_deadline"];
    BRP_warmGroup=createGroup [civilian,true];
    private _park=ASLToAGL (BRP_origin vectorAdd [2000,2000,0]);
    private _names=keys BRP_warmClasses; private _total=count _names;
    private _men=[]; private _vehicles=[]; private _n=0; private _i=0;
    while {_i<_total && {diag_tickTime<_deadline}} do {
        private _class=_names select _i;
        private _man=BRP_warmClasses get _class;
        private _o=if (_man) then {BRP_warmGroup createUnit [_class,_park,[],0,"CAN_COLLIDE"]} else {createVehicleLocal [_class,_park,[],0,"CAN_COLLIDE"]};
        if (!isNull _o) then {
            _o hideObject true; _o allowDamage false; _o enableSimulation false;
            if (_man) then {_men pushBack _o} else {_vehicles pushBack _o};
            _n=_n+1;
        };
        _i=_i+1;
        sleep 0;
    };
    sleep 0;
    {deleteVehicle _x;} forEach _men;
    {deleteVehicle _x;} forEach _vehicles;
    if (!isNull BRP_warmGroup) then {deleteGroup BRP_warmGroup;};
    [_n,_names select [_i]]
};
BRP_fnc_warmAnims={
    params ["_deadline"];
    private _group=createGroup [civilian,true];
    private _dummy=_group createUnit ["B_Soldier_F",ASLToAGL (BRP_origin vectorAdd [2000,2000,0]),[],0,"CAN_COLLIDE"];
    if (isNull _dummy) exitWith {deleteGroup _group; 0;};
    _dummy hideObject true; _dummy allowDamage false; _dummy enableSimulation false; _dummy setAnimSpeedCoef 0;
    private _n=0;
    {
        if (diag_tickTime>=_deadline) exitWith {};
        _dummy setAnimSpeedCoef 0;
        _dummy switchMove _x;
        _n=_n+1;
        sleep 0;
    } forEach (keys BRP_warmClips);
    deleteVehicle _dummy;
    deleteGroup _group;
    _n
};
// preloadSound stays: the measurement was a headless server with -nosound, so
// client audio cost is unmeasured, and the call is cheap. The zero-volume
// playSound3D calls over recorded file paths are gone: they allocated real
// sound objects for a cost the measurement puts at 0 ms.
BRP_fnc_warmSounds={
    params ["_deadline"];
    private _n=0;
    {
        if (diag_tickTime>=_deadline) exitWith {};
        preloadSound _x;
        _n=_n+1;
        sleep 0;
    } forEach (keys BRP_warmSounds);
    _n
};
BRP_fnc_warmParticles={
    params ["_deadline"];
    private _ps="#particlesource" createVehicleLocal (ASLToAGL (BRP_origin vectorAdd [2000,2000,0]));
    if (isNull _ps) exitWith {0;};
    _ps hideObject true;
    private _n=0;
    {
        if (diag_tickTime>=_deadline) exitWith {};
        _ps setParticleClass _x;
        _n=_n+1;
        sleep 0;
    } forEach (keys BRP_warmCloudlets);
    deleteVehicle _ps;
    _n
};
BRP_fnc_warmPass={
    if (!BRP_warmup) exitWith {diag_log "DREWSKI_WARMUP|skipped=true";};
    private _started=diag_tickTime;
    private _deadline=_started+(BRP_warmBudgetMs/1000);
    private _classes=0; private _anims=0; private _sounds=0; private _particles=0;
    private _unwarmed=[]; private _hit=false;
    startLoadingScreen ["Warming replay"];
    try {
        // The class pass owns the budget first and on its own: soldiers and
        // vehicles are the only kinds the measurement shows to be expensive.
        [BRP_warmClasses] call BRP_fnc_collectCloudlets;
        BRP_status="Warming classes";
        private _result=[_deadline] call BRP_fnc_warmClasses;
        _classes=_result select 0;
        _unwarmed=_result select 1;
        _hit=count _unwarmed>0;
        // The animation pass is opt-in because the measurement found no per-clip
        // cost: switchMove read 0 ms at every attempt in every session, and the
        // animation table loads once at boot (MovesType CfgMovesMaleSdr, about
        // 2.9 s in the server log) before any mission runs.
        if (BRP_warmAnims) then {
            BRP_status="Warming animations";
            _anims=[_deadline] call BRP_fnc_warmAnims;
        };
        // Both remaining passes are cheap and take only what the class pass left.
        BRP_status="Warming sounds";
        _sounds=[_deadline] call BRP_fnc_warmSounds;
        _particles=[_deadline] call BRP_fnc_warmParticles;
    } catch {
        diag_log format ["DREWSKI_WARMUP|error=%1",_exception];
    };
    endLoadingScreen;
    BRP_status="Replay ready";
    private _budget=if (_hit) then {format ["|budget=hit|unwarmed=%1",count _unwarmed]} else {""};
    diag_log format ["DREWSKI_WARMUP|classes=%1|anims=%2|sounds=%3|particles=%4|ms=%5%6",_classes,_anims,_sounds,_particles,round ((diag_tickTime-_started)*1000),_budget];
    if (_hit) then {
        if (count _unwarmed>10) then {_unwarmed=_unwarmed select [0,10];};
        diag_log format ["DREWSKI_WARMUP_UNWARMED|classes=%1",_unwarmed joinString ","];
    };
};
