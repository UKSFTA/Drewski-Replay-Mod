// Bullet whizz-by. soundFly is empty for every rifle round in weapons_f.pbo
// (BulletBase, B_65x39_Caseless, B_556x45_Ball). BulletBase does declare
// bulletFly1..12 in A3\sounds_f\arsenal\sfx\bullet_flyby, so the sample is read
// from there. No audio file is added.
BRP_whizz=true; BRP_whizzSeen=createHashMap; BRP_whizzTimes=[]; BRP_whizzLast=-1;
BRP_whizzWarned=false; BRP_whizzPlays=0; BRP_whizzSample=""; BRP_whizzResolved=false;
BRP_fnc_whizzSound={
    // Rifle rounds inherit BulletBase, which declares bulletFly1..12 samples
    // under A3\sounds_f\arsenal\sfx\bullet_flyby. soundFly is empty for every
    // rifle round, so the fly-by sample is chosen from bulletFly1..12.
    private _cfg=configFile >> "CfgAmmo" >> "BulletBase";
    private _sample="";
    private _index=(floor (random 12))+1;
    private _fly=getArray (_cfg >> (format ["bulletFly%1",_index]));
    if (_fly isEqualTo []) then {_fly=getArray (_cfg >> "bulletFly1");};
    if (_fly isNotEqualTo [] && {(_fly select 0) isEqualType ""}) then {_sample=_fly select 0;};
    if (_sample=="") then {
        private _crack=getArray (_cfg >> "supersonicCrackNear");
        if (_crack isNotEqualTo [] && {(_crack select 0) isEqualType ""}) then {_sample=_crack select 0;};
    };
    if (_sample!="" && {!BRP_whizzWarned}) then {
        BRP_whizzWarned=true;
        diag_log format ["DREWSKI_WHIZZ|sample=%1",_sample];
    };
    _sample
};
// Closest point of a segment to the camera, and the fraction along the segment.
BRP_fnc_whizzNear={
    params ["_a","_b","_p"];
    private _ab=_b vectorDiff _a;
    private _length=vectorMagnitude _ab;
    if (_length<0.0001) exitWith {[_p vectorDistance _a,0,_a]};
    private _f=((_p vectorDiff _a) vectorDotProduct _ab)/(_length*_length);
    _f=_f max 0 min 1;
    private _point=_a vectorAdd (_ab vectorMultiply _f);
    [_p vectorDistance _point,_f,_point]
};
BRP_fnc_whizzFrame={
    if (!BRP_whizz || {!BRP_playing}) exitWith {BRP_whizzLast=BRP_time;};
    // One config lookup per replay; a missing sample is a settled answer.
    if (!BRP_whizzResolved) then {
        BRP_whizzResolved=true;
        BRP_whizzSample=call BRP_fnc_whizzSound;
        if (BRP_whizzSample=="") then {diag_log "DREWSKI_WHIZZ|no sample in CfgAmmo BulletBase";};
    };
    if (BRP_whizzSample=="") exitWith {BRP_whizzLast=BRP_time;};
    private _camera=getPosASL BRP_camera;
    private _previous=BRP_whizzLast;
    {
        _x params ["_from","_until","_a","_b","_arc"];
        if (!_arc && {BRP_time>=(_from-250)} && {BRP_time<(_until+250)}) then {
            private _near=[_a,_b,_camera] call BRP_fnc_whizzNear;
            private _distance=_near select 0;
            if (_distance<3) then {
                private _hit=_from+((_until-_from)*(_near select 1));
                private _key=str [_from,_a];
                // One sound per shot: fire when this frame crosses the near point.
                if (!(_key in BRP_whizzSeen) && {_hit<=BRP_time} && {(_previous<0 || {_hit>_previous})}) then {
                    BRP_whizzTimes=BRP_whizzTimes select {_x>BRP_time-1000};
                    if (count BRP_whizzTimes<4) then {
                        BRP_whizzSeen set [_key,BRP_time+2000];
                        BRP_whizzTimes pushBack BRP_time; BRP_whizzPlays=BRP_whizzPlays+1;
                        playSound3D [BRP_whizzSample,objNull,false,_near select 2,1,1,60,0,true];
                    };
                };
            };
        };
    } forEach (BRP_traceBuckets getOrDefault [floor (BRP_time/250),[]]);
    private _stale=[];
    {if ((_y)<BRP_time) then {_stale pushBack _x;};} forEach BRP_whizzSeen;
    {BRP_whizzSeen deleteAt _x;} forEach _stale;
    BRP_whizzLast=BRP_time;
};
BRP_fnc_clearWhizz={
    BRP_whizzSeen=createHashMap;
};
