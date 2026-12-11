// Load-time preparation. Decode every replay page once, prepare every chunk
// index, then warm the assets the replay uses while a loading screen gives the
// scripts a larger frame budget. Every step logs one line and every step yields
// to the loading screen, so no playback frame pays for this work.
if (isNil "BRP_warmup") then {BRP_warmup=true;};
// Compressed bytes held as decoded text. Above the cap the replay reads each
// page on demand, as before, and one log line states the fallback.
BRP_pageCacheCap=8*1024*1024;
BRP_warmBudgetMs=5000;
BRP_warmClasses=createHashMap; BRP_warmAnims=createHashMap;
BRP_warmSounds=createHashMap; BRP_warmFiles=createHashMap; BRP_warmCloudlets=createHashMap;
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
BRP_fnc_noteWarm={
    params ["_text"];
    if (BRP_warmScan>60000) exitWith {};
    BRP_warmScan=BRP_warmScan+1;
    if (count _text<3 || {count _text>48}) exitWith {};
    private _lower=toLower _text;
    if ((_lower select [(count _lower)-4]) in [".ogg",".wss",".wav"]) exitWith {
        if (count BRP_warmFiles<256) then {BRP_warmFiles set [_text,true];};
    };
    if (isClass (configFile >> "CfgSounds" >> _text)) exitWith {BRP_warmSounds set [_text,true];};
    if (isClass (configFile >> "CfgCloudlets" >> _text)) exitWith {BRP_warmCloudlets set [_text,true];};
    if (isClass (configFile >> "CfgAmmo" >> _text)) then {
        private _sample=[configFile >> "CfgAmmo" >> _text] call BRP_fnc_soundSample;
        if (_sample!="") then {BRP_warmFiles set [_sample,true];};
    };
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
    {
        private _def=_x select 1;
        if (count _def>3) then {
            private _class=_def select 3;
            if (_class!="" && {isClass (configFile >> "CfgVehicles" >> _class)}) then {
                BRP_warmClasses set [_class,(_def select 5)==0];
            };
        };
    } forEach (_prepared select 0);
    {
        private _track=_y;
        {
            if (count _x>=2) then {
                if ((_x select 1)!="") then {BRP_warmAnims set [_x select 1,true];};
                if (count _x>=3 && {(_x select 2)!=""}) then {BRP_warmAnims set [_x select 2,true];};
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
    {"RocketBacksmokeRPG","RocketBacksmokeNLAW"} apply {if (isClass (configFile >> "CfgCloudlets" >> _x)) then {BRP_warmCloudlets set [_x,true];};};
};
BRP_fnc_warmClasses={
    params ["_deadline"];
    BRP_warmGroup=createGroup [civilian,true];
    private _park=ASLToAGL (BRP_origin vectorAdd [2000,2000,0]);
    private _men=[]; private _vehicles=[]; private _n=0;
    {
        if (diag_tickTime>=_deadline) exitWith {};
        private _class=_x; private _man=_y;
        private _o=if (_man) then {BRP_warmGroup createUnit [_class,_park,[],0,"CAN_COLLIDE"]} else {createVehicleLocal [_class,_park,[],0,"CAN_COLLIDE"]};
        if (!isNull _o) then {
            _o hideObject true; _o allowDamage false; _o enableSimulation false;
            if (_man) then {_men pushBack _o} else {_vehicles pushBack _o};
            _n=_n+1;
            sleep 0;
            5 preloadObject _o;
        };
    } forEach BRP_warmClasses;
    sleep 0;
    {deleteVehicle _x;} forEach _men;
    {deleteVehicle _x;} forEach _vehicles;
    if (!isNull BRP_warmGroup) then {deleteGroup BRP_warmGroup;};
    _n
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
    } forEach (keys BRP_warmAnims);
    deleteVehicle _dummy;
    deleteGroup _group;
    _n
};
BRP_fnc_warmSounds={
    params ["_deadline"];
    private _pos=ASLToAGL (BRP_origin vectorAdd [2000,2000,0]);
    private _n=0;
    {
        if (diag_tickTime>=_deadline) exitWith {};
        preloadSound _x;
        _n=_n+1;
        sleep 0;
    } forEach (keys BRP_warmSounds);
    {
        if (diag_tickTime>=_deadline) exitWith {};
        private _file=[_x] call BRP_fnc_audioFile;
        if (_file!="") then {
            playSound3D [_file,objNull,false,_pos,0,1,20,0,true];
            _n=_n+1;
        };
        sleep 0;
    } forEach (keys BRP_warmFiles);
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
    startLoadingScreen ["Warming replay"];
    try {
        [BRP_warmClasses] call BRP_fnc_collectCloudlets;
        _classes=[_deadline] call BRP_fnc_warmClasses;
        BRP_status="Warming animations";
        _anims=[_deadline] call BRP_fnc_warmAnims;
        BRP_status="Warming sounds";
        _sounds=[_deadline] call BRP_fnc_warmSounds;
        _particles=[_deadline] call BRP_fnc_warmParticles;
    } catch {
        diag_log format ["DREWSKI_WARMUP|error=%1",_exception];
    };
    endLoadingScreen;
    BRP_status="Replay ready";
    diag_log format ["DREWSKI_WARMUP|classes=%1|anims=%2|sounds=%3|particles=%4|ms=%5",_classes,_anims,_sounds,_particles,round ((diag_tickTime-_started)*1000)];
};
