// Decoded page text held from load. The loader fills it only under its byte cap,
// so a large replay keeps the on-demand path.
BR116_pageCache=createHashMap;
BR116_pageCacheBytes=0;
// HEMTT 1.24.0 does not know ctrlWebBrowserAction, an Arma 3 2.20 command, and
// refuses the whole file when it meets one, which would hide every other line
// in here from the gate. The primitive is therefore stated once as code, and
// the gate reads the rest of the file.
BR116_fnc_inflatePage=call compile ("{
    params ['_text'];
    controlNull ctrlWebBrowserAction ['Inflate',_text]
}");
BR116_fnc_readPage={
    params ["_name"];
    private _cached=BR116_pageCache getOrDefault [_name,""];
    if (_cached!="") exitWith {_cached};
    private _page=loadFile ("replay\"+_name);
    if ((_page select [0,6]) isNotEqualTo "~Z362~") exitWith {_page};
    private _parts=((_page select [6]) splitString (toString [10,13])) apply {
        private _text=[_x] call BR116_fnc_inflatePage;
        if (isNil "_text" || {_text isEqualTo ""}) then {throw format ["Unreadable compressed replay page %1",_name]};
        _text
    };
    _parts joinString ""
};
