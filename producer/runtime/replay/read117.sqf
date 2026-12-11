// Decoded page text held from load. The loader fills it only under its byte cap,
// so a large replay keeps the on-demand path.
BR116_pageCache=createHashMap;
BR116_pageCacheBytes=0;
BR116_fnc_readPage={
    params ["_name"];
    private _cached=BR116_pageCache getOrDefault [_name,""];
    if (_cached!="") exitWith {_cached};
    private _page=loadFile ("replay\"+_name);
    if !((_page select [0,6]) isEqualTo "~Z362~") exitWith {_page};
    private _parts=((_page select [6]) splitString (toString [10,13])) apply {
        private _text=controlNull ctrlWebBrowserAction ["Inflate",_x];
        if (isNil "_text" || {_text isEqualTo ""}) then {throw format ["Unreadable compressed replay page %1",_name]};
        _text
    };
    _parts joinString ""
};
/* Only compact F362 cue lists use this decoder. */
DRM362_fnc_expandFlights={
    params ["_packed"];
    if !((_packed param [0,[]]) isEqualTo "F362") exitWith {_packed};
    _packed params ["_tag","_count","_other","_tracks"];
    private _rows=[];_rows resize _count;
    {_rows set [_x select 0,_x select 1]} forEach _other;
    {
        _x params ["_actor","_flight","_start","_pos","_origin","_scale","_columns"];
        _origin params ["_sx","_sy","_sz"];
        _columns params ["_slots","_indices","_times","_ends","_dx","_dy","_dz"];
        private _slot=0;private _index=0;private _time=0;private _end=0;
        {
            _slot=_slot+_x;_index=_index+(_indices select _forEachIndex);
            _time=_time+(_times select _forEachIndex);_end=_end+(_ends select _forEachIndex);
            _sx=_sx+(_dx select _forEachIndex);_sy=_sy+(_dy select _forEachIndex);_sz=_sz+(_dz select _forEachIndex);
            private _next=[_sx/_scale,_sy/_scale,_sz/_scale];
            _rows set [_slot,[_index,["f",_time,_actor,"flight",_flight,_start,_end,_pos,_next]]];
            _start=_end;_pos=_next;
        } forEach _slots;
    } forEach _tracks;
    _rows
};
// At most 32 small triangular matrices are retained (11,440 numeric entries).
DRM362_prefixMatrices=createHashMap;
DRM362_zipColumns=createHashMap;
DRM362_fnc_expandTracks={
    params ["_packet",["_seekOnly",false]];
    if !((_packet param [0,""]) isEqualTo "D362") exitWith {_packet};
    {
        {
            private _run=_x;
            private _streams=_run select 2;
            if (_seekOnly) then {_streams=_streams select [0,2]};
            private _first=_streams select 0;
            private _n=count (_first select ([2,1] select ((_first select 0)==0)));
            private _triangle=[];
            if (_n<=32 && {_n>0}) then {
                _triangle=DRM362_prefixMatrices getOrDefault [_n,[]];
                if (_triangle isEqualTo []) then {
                    for "_i" from 0 to (_n-1) do {
                        private _r=[];
                        for "_j" from 0 to (_n-1) do {_r pushBack ([0,1] select (_j>=_i))};
                        _triangle pushBack _r;
                    };
                    DRM362_prefixMatrices set [_n,_triangle];
                };
            };
            private _rows=[];
            // Typical seek runs need only the ordinal and millisecond columns.
            if (_seekOnly && {!(_triangle isEqualTo [])} &&
                {(_first select [0,2]) isEqualTo [1,1]} &&
                {((_streams select 1) select [0,2]) isEqualTo [1,1]}) then {
                _rows=matrixTranspose ([_first select 2,(_streams select 1) select 2] matrixMultiply _triangle);
            } else {
                private _data=[];
                {
                    _x params ["_kind","_arg"];
                    private _column=switch (_kind) do {
                        case -1: {_data select _arg};
                        case 0: {_arg};
                        default {
                            private _axes=if (_triangle isEqualTo []) then {
                                (_x select [2]) apply {
                                    private _sum=0;
                                    if (_arg==1) then {_x apply {_sum=_sum+_x;_sum}}
                                    else {_x apply {_sum=_sum+_x;_sum/_arg}}
                                }
                            } else {
                                private _values=(_x select [2]) matrixMultiply _triangle;
                                if (_arg!=1) then {_values=_values apply {_x apply {_x/_arg}}};
                                _values
                            };
                            if (_kind==1) then {_axes select 0} else {matrixTranspose _axes}
                        };
                    };
                    _data pushBack _column;
                } forEach _streams;
                // The native transpose accepts numbers only. These rows can contain
                // actual vector arrays, raw values and aliases. Generate fixed-width
                // row assembly once using only integer indices created here.
                private _width=count _data;
                if (_width<=32) then {
                    private _zip=DRM362_zipColumns get _width;
                    if (isNil "_zip") then {
                        private _terms=["_x"];
                        private _decl=[];
                        for "_i" from 1 to (_width-1) do {
                            _decl pushBack format ["private _c%1=_data select %1;",_i];
                            _terms pushBack format ["_c%1 select _j",_i];
                        };
                        _zip=compile ((_decl joinString "")+"private _j=-1;(_data select 0) apply {_j=_j+1;["+(_terms joinString ",")+"]}");
                        DRM362_zipColumns set [_width,_zip];
                    };
                    _rows=call _zip;
                } else {
                    private _j=-1;
                    _rows=(_data select 0) apply {_j=_j+1;_data apply {_x select _j}};
                };
            };
            _run set [2,_rows];
        } forEach (_x select 1);
    } forEach (_packet select 7);
    _packet set [6,[_packet select 6] call DRM362_fnc_expandFlights];
    _packet set [0,"BT83"];
    _packet
};
