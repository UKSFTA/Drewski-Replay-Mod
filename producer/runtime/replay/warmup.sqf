// Load-time page preparation. Decode every replay page once and prepare every
// chunk index, so no playback frame pays for the first read of either. Progress
// goes through BRP_status and each step logs one line.
// Compressed bytes held as decoded text. Above the cap the replay reads each
// page on demand, as before, and one log line states the fallback.
BRP_pageCacheCap=8*1024*1024;
BRP_chunkIndexes=createHashMap;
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
                BR116_pageCache set [_x,[_x] call BR116_fnc_readPage];
            };
        };
        _done=_done+1;
        if (_progress && {(_done mod 8)==0}) then {BRP_status=format ["Reading replay %1%%",round (100*_done/_total)];};
    } forEach _names;
    diag_log format ["DREWSKI_PAGES|cached=%1|bytes=%2|pages=%3|ms=%4",BRP_pageCacheEnabled,BR116_pageCacheBytes,_total,round ((diag_tickTime-_started)*1000)];
};
// One prepared chunk index per chunk. The loader keeps them only when the page
// cache is enabled, so a large replay does not hold two copies of the data.
BRP_fnc_prebuildChunks={
    params [["_progress",true]];
    private _started=diag_tickTime;
    private _count=(BRP_manifest select 5) max 1; private _done=0;
    BRP_chunkIndexes=createHashMap;
    for "_i" from 0 to (_count-1) do {
        try {
            private _loaded=[_i] call BR362_fnc_readChunkData;
            if (BRP_pageCacheEnabled) then {BRP_chunkIndexes set [_i,_loaded];};
        } catch {diag_log format ["DREWSKI_PAGES|chunk=%1|error=%2",_i,_exception];};
        _done=_done+1;
        if (_progress && {(_done mod 8)==0}) then {BRP_status=format ["Preparing replay %1%%",round (100*_done/_count)];};
        if ((_done mod 4)==0) then {sleep 0;};
    };
    diag_log format ["DREWSKI_PAGES|indexes=%1|retained=%2|chunks=%3|ms=%4",count BRP_chunkIndexes,BRP_pageCacheEnabled,_count,round ((diag_tickTime-_started)*1000)];
};
