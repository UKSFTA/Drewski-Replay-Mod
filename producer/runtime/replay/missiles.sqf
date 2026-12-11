// Reconstructed missiles, rockets and launcher rounds. The recorder deletes the
// native round on the firing frame, so playback rebuilds the flight as a simple
// object that follows the recorded path. Highlight lines remain the fallback.
BRP_missileModels=true; BRP_missilePaths=createHashMap; BRP_missileBuckets=createHashMap;
BRP_missileObjects=createHashMap; BRP_missileFallbacks=0; BRP_missileWarned=false;
// Shot rows carry the ammunition class directly, or the magazine that loaded it.
BRP_fnc_missileClass={
    params ["_r"];
    private _kind=_r select 3;
    private _ammo="";
    if (_kind in ["shot","turretShot"]) then {
        _ammo=if (count _r>=13) then {_r select 12} else {""};
        if (_ammo=="" && {count _r==9} && {_kind=="turretShot"}) then {_ammo=_r select 8;};
        if (_ammo=="" && {count _r>=12}) then {
            private _mag=_r select 10;
            if (_mag!="") then {_ammo=getText (configFile >> "CfgMagazines" >> _mag >> "ammo");};
        };
    } else {
        // A flight that began in an earlier chunk is named by its impact or blast.
        private _at=if (_kind=="path") then {5} else {6};
        _ammo=_r param [_at,""];
    };
    // Legacy blast rows name the magazine instead of the ammunition.
    if (_ammo select [0,4]=="mag:") then {_ammo=getText (configFile >> "CfgMagazines" >> (_ammo select [4]) >> "ammo");};
    _ammo
};
// Returns the model and whether the class is a projectile class at all.
BRP_fnc_missileModel={
    params ["_ammo"];
    if (_ammo=="") exitWith {["",false]};
    private _cfg=configFile >> "CfgAmmo" >> _ammo;
    // A missing class means this client lacks the mod the recording needs.
    if (!isClass _cfg) exitWith {["",true]};
    private _sim=toLower getText (_cfg >> "simulation");
    // Bullets, thrown rounds and countermeasure flares already have a visual path.
    if (_sim=="shotbullet" || {(_sim find "shotcm")==0} || {_sim in ["shotgrenade","shotsmoke","shotsmokex","shotilluminating","shottimebomb","shotmine"]}) exitWith {["",false]};
    private _model=getText (_cfg >> "model");
    if (_model!="" && {toLower _model find ".p3d"<0}) then {_model=_model+".p3d";};
    [_model,true]
};
// Index in replay time. Each shot key pairs with its recorded flight segments.
BRP_fnc_buildMissiles={
    params ["_events"];
    private _models=createHashMap;
    private _thrown=createHashMap;
    private _cache=createHashMap;
    {
        if ((_x select 0)=="f") then {
            private _kind=_x select 3;
            if (_kind=="throw") then {_thrown set [_x select 4,true];};
            if (_kind in ["shot","turretShot","impact","blast","path"]) then {
                private _ammo=[_x] call BRP_fnc_missileClass;
                if (_ammo!="") then {
                    private _known=_cache getOrDefault [_ammo,[]];
                    if (count _known==0) then {
                        _known=[_ammo] call BRP_fnc_missileModel; _cache set [_ammo,_known];
                        // One count per ammunition class keeps the log bounded.
                        if ((_known select 0)=="" && {_known select 1}) then {
                            BRP_missileFallbacks=BRP_missileFallbacks+1;
                            if (!BRP_missileWarned) then {BRP_missileWarned=true; diag_log format ["DREWSKI_MISSILES|fallback=%1",_ammo];};
                        };
                    };
                    if ((_known select 0)!="") then {_models set [_x select 4,_known select 0];};
                };
            };
        };
    } forEach _events;
    // A thrown round is an arc with its own path; drop its launch shot.
    {if (_thrown getOrDefault [_x,false]) then {_models deleteAt _x;};} forEach keys _models;
    private _paths=createHashMap;
    private _total=0;
    {
        if ((_x select 0)=="f" && {(_x select 3)=="flight"} && {_total<2048}) then {
            private _model=_models getOrDefault [_x select 4,""];
            private _entry=if (_model=="") then {[]} else {_paths getOrDefault [_x select 4,[]]};
            if (_model!="" && {count _entry==0} && {count _paths<256}) then {
                _entry=[_model,[]]; _paths set [_x select 4,_entry];
            };
            if (count _entry==2 && {(_x select 6)>(_x select 5)}) then {
                private _segments=_entry select 1;
                if (count _segments<512) then {
                    _segments pushBack [(_x select 5),(_x select 6),([_x select 7] call BRP_fnc_worldPosition),([_x select 8] call BRP_fnc_worldPosition)];
                    _total=_total+1;
                };
            };
        };
    } forEach _events;
    private _buckets=createHashMap;
    {
        private _key=_x; private _segments=(_y select 1);
        _segments sort true;
        {
            private _last=floor ((_x select 1)/250);
            for "_slot" from (floor ((_x select 0)/250)) to _last do {
                private _items=_buckets getOrDefault [_slot,[]];
                _items pushBackUnique _key; _buckets set [_slot,_items];
            };
        } forEach _segments;
    } forEach _paths;
    if (_total>0 && {!BRP_missileWarned}) then {BRP_missileWarned=true; diag_log format ["DREWSKI_MISSILES|paths=%1|segments=%2",count _paths,_total];};
    [_paths,_buckets]
};
// Position and travel vector at a replay time, interpolated between segments.
BRP_fnc_missilePoint={
    params ["_time","_segments"];
    if (count _segments==0) exitWith {[]};
    private _low=0; private _high=(count _segments)-1; private _at=0;
    while {_low<=_high} do {
        private _mid=floor ((_low+_high)/2);
        if (((_segments select _mid) select 0)<=_time) then {_at=_mid; _low=_mid+1;} else {_high=_mid-1;};
    };
    private _segment=_segments select _at;
    private _span=(_segment select 1)-(_segment select 0);
    private _f=if (_span>0) then {((_time-(_segment select 0))/_span) max 0 min 1} else {1};
    private _delta=(_segment select 3) vectorDiff (_segment select 2);
    [(_segment select 2) vectorAdd (_delta vectorMultiply _f),_delta]
};
BRP_fnc_missileUp={
    params ["_dir"];
    private _up=[0,0,1];
    if ((_dir vectorDotProduct _up)>0.98 || {(_dir vectorDotProduct _up)<-0.98}) then {_up=[0,1,0];};
    private _right=_dir vectorCrossProduct _up;
    if (vectorMagnitude _right<0.0001) exitWith {[0,1,0]};
    vectorNormalized (_right vectorCrossProduct _dir)
};
BRP_fnc_missileFrame={
    if (!BRP_playing && {isMultiplayer}) exitWith {
        if (count BRP_missileObjects>0) then {call BRP_fnc_clearMissiles;};
    };
    if (!BRP_missileModels) exitWith {
        if (count BRP_missileObjects>0) then {call BRP_fnc_clearMissiles;};
    };
    private _camera=getPosASL BRP_camera;
    // Object count is bounded independently of the recorded projectile count.
    private _visible=createHashMap;
    {
        if (count _visible<24) then {
            private _entry=BRP_missilePaths getOrDefault [_x,[]];
            if (count _entry==2) then {
                private _sample=[BRP_time,_entry select 1] call BRP_fnc_missilePoint;
                if (count _sample==2) then {
                    private _pos=_sample select 0;
                    private _delta=_sample select 1;
                    if (_pos distance _camera<1500) then {
                        private _object=BRP_missileObjects getOrDefault [_x,objNull];
                        if (isNull _object) then {
                            _object=createSimpleObject [_entry select 0,_pos,true];
                            if (isNull _object) then {
                                BRP_missileFallbacks=BRP_missileFallbacks+1;
                                if (!BRP_missileWarned) then {BRP_missileWarned=true; diag_log format ["DREWSKI_MISSILES|fallback=%1",(_entry select 0)];};
                            } else {BRP_missileObjects set [_x,_object];};
                        };
                        if (!isNull _object) then {
                            _object setPosWorld _pos;
                            if (vectorMagnitude _delta>0.0001) then {
                                private _dir=vectorNormalized _delta;
                                _object setVectorDirAndUp [_dir,[_dir] call BRP_fnc_missileUp];
                            };
                            _visible set [_x,true];
                        };
                    };
                };
            };
        };
    } forEach (BRP_missileBuckets getOrDefault [floor (BRP_time/250),[]]);
    {if (isNil {_visible get _x}) then {deleteVehicle (BRP_missileObjects get _x); BRP_missileObjects deleteAt _x;};} forEach keys BRP_missileObjects;
};
BRP_fnc_clearMissiles={
    {deleteVehicle _y;} forEach BRP_missileObjects; BRP_missileObjects=createHashMap;
};
