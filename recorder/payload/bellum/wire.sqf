// Lossless disk transport only. Capture cadence/precision and owner transport stay unchanged.
// Runs inside emit's unscheduled critical section. Commit is the successful log write;
// on an oversized/rejected packet reset caches so no future row depends on that packet.
BAR_fnc_wireReset = {
    BAR_wireMotion = createHashMap;
    BAR_wireLookup = createHashMap;
    BAR_wireSlots = [];
    BAR_wireNext = 0;
};
call BAR_fnc_wireReset;
// Test native integer formatting, including values beyond str's six significant digits.
private _probe=[12345678,-12345678,16777216,999999,1000000,[1114111,255,0]];
private _text="";
isNil {toFixed 0; _text=str _probe; toFixed -1;};
BAR_wireNative=((parseSimpleArray _text) isEqualTo _probe);
diag_log format ["BELLUM encoder71 fixedInteger=%1 probe=%2",BAR_wireNative,_text];
BAR_wireAlphabet = toArray "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
BAR_fnc_wireBase64 = {
    private _out = [];
    for "_i" from 0 to (count _this - 1) step 3 do {
        private _a = _this select _i;
        private _b = _this param [_i+1,0];
        private _c = _this param [_i+2,0];
        _out append [BAR_wireAlphabet select (floor (_a/4)),BAR_wireAlphabet select ((_a mod 4)*16+floor (_b/16)),
            if (_i+1<count _this) then {BAR_wireAlphabet select ((_b mod 16)*4+floor (_c/64))} else {61},
            if (_i+2<count _this) then {BAR_wireAlphabet select (_c mod 64)} else {61}];
    };
    toString _out
};
// Decimal text for a long modded shot identity can exceed one RPT line.
// Only unpack and repack the ASCII suffix when the normal short path is insufficient.
BAR_fnc_wireShot = {
    private _bytes=[];
    for "_i" from 11 to (count _this-1) do {
        private _word=_this select _i;
        _bytes pushBack (floor (_word/128));
        private _second=_word mod 128;
        if (_second>0) then {_bytes pushBack _second;};
    };
    private _row=_this select [0,11];
    _row set [0,"sx"];
    _row pushBack (_bytes call BAR_fnc_wireBase64);
    _row
};
BAR_fnc_wireRow = {
    params ["_r","_token"];
    private _tag = _r select 0;
    private _out = _r;
    if (_tag == "rm") then {
        private _id = _r select 2;
        private _old = BAR_wireMotion getOrDefault [_id,[]];
        private _fullAt = _r select 1;
        // Exact integer subtraction in SQF's float range; larger values stay absolute.
        private _safe = ({abs _x>8000000} count (_r select [3])) == 0;
        if (_safe && {count _old>0} && {count (_old select 0)==count _r} && {(_r select 1)>=((_old select 0) select 1)} && {(_r select 1)-(_old select 2)<5000}) then {
            private _prev = _old select 0;
            private _lo = 0; private _hi = 0; private _diff = []; private _wide = false;
            for "_i" from 3 to (count _r-1) do {
                if ((_r select _i)!=(_prev select _i)) then {
                    private _bit = _i-3;
                    if (_bit<14) then {_lo=_lo+2^_bit;} else {_hi=_hi+2^(_bit-14);};
                    // A difference outside the ranged proof keeps the row absolute, so the
                    // serializer never meets an integer the startup probe did not cover.
                    private _step = (_r select _i)-(_prev select _i);
                    if (abs _step>8000000) then {_wide=true;};
                    _diff pushBack _step;
                };
            };
            private _delta = ["rd",_r select 1,_id,_old select 1,_lo,_hi]+_diff;
            if (!_wide && {count str _delta < count str _r}) then {_out=_delta; _fullAt=_old select 2;};
        };
        if (count BAR_wireMotion>16384) then {BAR_wireMotion=createHashMap;};
        if (_safe) then {BAR_wireMotion set [_id,[+_r,_token,_fullAt]];} else {BAR_wireMotion deleteAt _id;};
    };
    if (_tag == "rs" && {count _r==9}) then {
        private _bytes = _r select 8;
        // Unicode code arrays outside byte range retain their original representation.
        if (count _bytes>12 && {({(_x<0)||{_x>255}} count _bytes)==0}) then {
            private _key = str _bytes;
            private _slot = BAR_wireLookup getOrDefault [_key,-1];
            private _entry = if (_slot<0) then {[]} else {BAR_wireSlots select _slot};
            if (_slot>=0 && {diag_tickTime-(_entry select 2)<30}) then {
                _out=(_r select [0,8])+[_slot,_entry select 1]; _out set [0,"rr"];
            } else {
                if (_slot<0) then {
                    _slot=BAR_wireNext; BAR_wireNext=(BAR_wireNext+1) mod 4096;
                    if (_slot<count BAR_wireSlots) then {BAR_wireLookup deleteAt ((BAR_wireSlots select _slot) select 0);};
                };
                BAR_wireSlots set [_slot,[_key,_token,diag_tickTime]];
                BAR_wireLookup set [_key,_slot];
                if (BAR_wireNative) then {
                    _out=(_r select [0,8])+[_slot,_bytes]; _out set [0,"ra"];
                } else {_out=(_r select [0,8])+[_slot,_bytes call BAR_fnc_wireBase64]; _out set [0,"rc"];};
            };
        };
    };
    if (_tag == "gone") then {BAR_wireMotion deleteAt (_r select 2);};
    _out
};
BAR_fnc_wireText = {
    if ((_this select 0) in ["rm","rd","rc","rr","rs","ra","killed","sx","speech"]) exitWith {
        // Caller holds an unscheduled critical section. Restore default immediately.
        // Only quantized integer records take this path; schema fractions are untouched.
        if (!BAR_wireNative) exitWith {"["+((_this apply {if (_x isEqualType 0) then {_x toFixed 0} else {str _x}}) joinString ",")+"]"};
        toFixed 0; private _text=str _this; toFixed -1; _text
    };
    str _this
};
