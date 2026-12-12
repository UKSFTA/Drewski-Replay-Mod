// Aggregate diagnostics only; no per-frame RPT writes.
BRP_profileEvent=0; BRP_profileRender=0; BRP_profileEffects=0;
BRP_profileMax=[0,0,0,0,0]; BRP_profileNext=diag_tickTime+5;
BRP_poseStats=[0,0,0,0,0];
BR90_pitchPeak=0;
// One bump per applied pose. These five counters are the only thing that says
// which clock drove a body, so they are not gated: the previous call site read
// a mission variable that nothing sets, and every line in the field report was
// zeros because of it.
BRP_fnc_countPose={
    params ["_o","_native"];
    private _slot=parseNumber (_native);
    BRP_poseStats set [_slot,(BRP_poseStats select _slot)+1];
    if (!_native) exitWith {
        if (count (_o getVariable ["BRP_poseProbe",[]])>0) then {_o setVariable ["BRP_poseProbe",[]]};
    };
    private _actual=animationState _o;
    private _p=_o getUnitMovesInfo 0;
    private _last=_o getVariable ["BRP_poseProbe",[]];
    private _since=BRP_time;
    if (count _last==4 && {(_last select 0)==_actual} && {BRP_time-(_last select 3)<250} && {abs (_p-(_last select 1))<0.00001}) then {
        _since=_last select 2;
        BRP_poseStats set [2,(BRP_poseStats select 2)+1];
        BRP_poseStats set [3,(BRP_poseStats select 3) max (BRP_time-_since)];
    };
    _o setVariable ["BRP_poseProbe",[_actual,_p,_since,BRP_time]];
};
BRP_poseNext=diag_tickTime+5;
// Emitting and resetting live together so a viewer frame and a headless frame
// report the same five counters over the same window length.
BRP_fnc_profileAnimation={
    diag_log format ["Drewski Replay Mod animation t=%1 [sampled frames,native frames,native unchanged-phase frames,max native hold ms,transition requests]=%2",BRP_time,BRP_poseStats];
    BRP_poseStats=[0,0,0,0,0];
};
BRP_fnc_profileFrame={
    params ["_start","_gap"];
    private _values=[_gap*1000,(diag_tickTime-_start)*1000,BRP_profileEvent,BRP_profileRender,BRP_profileEffects];
    {BRP_profileMax set [_forEachIndex,_x max (BRP_profileMax select _forEachIndex)];} forEach _values;
    if (diag_tickTime>=BRP_profileNext) then {
        diag_log format ["Drewski Replay Mod viewer actors=%1 active=%2 outsideRange=%3 rangeM=%4 fps=%5 pitchDrawPeakMs=%6",count BRP_actors,count BR102_near,(count BRP_actors)-(count BR102_near),round BR102_range,round diag_fps,BR90_pitchPeak];
        BR90_pitchPeak=0;
        diag_log format ["Drewski Replay Mod timing t=%1 max ms [frame gap,total replay,event,actors,effects]=%2 native fallbacks=%3",BRP_time,BRP_profileMax,BRP_nativeFallbacks];
        call BRP_fnc_profileAnimation;
        BRP_profileMax=[0,0,0,0,0]; BRP_profileNext=diag_tickTime+5;
    };
};
