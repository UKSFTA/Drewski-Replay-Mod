// Index in replay time. A pause keeps the trail stationary and a seek selects a fresh index.
BRP_traceBuckets=createHashMap;
BRP_bulletLines=false;
BRP_arcLines=false;
BRP_fnc_drawHighlights={
    {
        _x params ["_from","_until","_a","_b","_arc","_tail","_color","_tracer"];
        if (count _tracer==3 && {BRP_time>=(_tracer select 0)} && {BRP_time<(_tracer select 1)} && {BRP_time>=_from && {BRP_time<_until}}) then {
            private _delta=_b vectorDiff _a;
            private _head=_a vectorAdd (_delta vectorMultiply ((BRP_time-_from)/(_until-_from)));
            private _back=_head vectorDiff (_delta vectorMultiply (((BRP_time-_from) min 7)/(_until-_from)));
            drawLine3D [ASLToAGL _back,ASLToAGL _head,_tracer select 2];
        };
        if ((if (_arc) then {BRP_arcLines} else {BRP_bulletLines}) && {BRP_time>=_from} && {BRP_time<_until+_tail}) then {
            private _dt=_until-_from;
            private _direction=_b vectorDiff _a;
            private _head=((BRP_time-_from)/_dt) min 1;
            private _back=((BRP_time-_tail-_from)/_dt) max 0;
            drawLine3D [ASLToAGL (_a vectorAdd (_direction vectorMultiply _back)),ASLToAGL (_a vectorAdd (_direction vectorMultiply _head)),_color];
        };
    } forEach (BRP_traceBuckets getOrDefault [floor (BRP_time/250),[]]);
};


