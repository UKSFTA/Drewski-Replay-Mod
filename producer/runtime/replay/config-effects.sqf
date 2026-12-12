// Resolve the EFFECT definition from the currently loaded vanilla/mod config.
// No mod files are copied and no ammunition or explosion damage is created.
BR89_cloudletOK=createHashMap;
BR89_fnc_standaloneCloudlet={
    params ["_type"];
    private _cached=BR89_cloudletOK get _type;
    if (!isNil "_cached") exitWith {_cached};
    private _cfg=configFile >> "CfgCloudlets" >> _type;
    private _ok=true;
    {
        private _text=toLower (if (isArray _x) then {str getArray _x} else {getText _x});
        if (["intensity","surfnormal","inspeed","indir","outspeed","outdir","dustness","surfcolor","surfacespeed","directionlocal","directionx","directiony","directionz","humidity","disttosurface"] findIf {_text find _x>=0}>=0) exitWith {_ok=false};
    } forEach configProperties [_cfg,"isArray _x || isText _x",true];
    BR89_cloudletOK set [_type,_ok];_ok
};
BRP_fnc_configExplosion={
    params ["_ammo","_pos",["_surface",""]];
    private _effect=getText (configFile >> "CfgAmmo" >> _ammo >> "explosionEffects");
    if (_surface!="") then {_effect=getText (configFile >> "CfgAmmo" >> _ammo >> "HitEffects" >> _surface);};
    private _cfg=configFile >> _effect;
    if (_effect=="" || {!isClass _cfg}) exitWith {false};
    private _made=0;
    {
        private _type=getText (_x >> "type");
        private _simulation=toLower getText (_x >> "simulation");
        if (_simulation=="particles" && {isClass (configFile >> "CfgCloudlets" >> _type)} && {[_type] call BR89_fnc_standaloneCloudlet} && {count BRP_fxTransient<120}) then {
            private _relative=getArray (_x >> "position");
            // A width of three is tested first, so the type test never reads an empty array.
            if (count _relative!=3 || {!(_relative isEqualTypeAll 0)}) then {_relative=[0,0,0];};
            private _ps="#particlesource" createVehicleLocal (ASLToAGL _pos);
            _ps setPosASL (_pos vectorAdd _relative);
            _ps setParticleClass _type;
            _ps setParticleFire [0,0,0];
            private _life=getNumber (_x >> "lifeTime");
            BRP_fxTransient pushBack [_ps,diag_tickTime+((_life max 0.06) min 10)];
            _made=_made+1;
        };
    } forEach (configProperties [_cfg,"isClass _x",true]);
    if (!(missionNamespace getVariable ["BRP_loggedExplosion",false])) then {
        diag_log format ["Drewski Replay Mod explosion effect: %1 -> %2 (%3 particle layers)",_ammo,_effect,_made];
        BRP_loggedExplosion=true;
    };
    _made>0
};
BRP_fnc_impact={
    params ["_pos"];
    // Recorded collision only; surface/material was not captured, so use neutral dust.
    drop [["\A3\Data_F\ParticleEffects\Universal\Universal",16,7,1,0],"","Billboard",0,0.4,_pos,[0,0,0.6],0,1.275,1,0.1,[0.06,0.28,0.4],[[0.45,0.4,0.32,0.6],[0.45,0.4,0.32,0]],[0],0,0,"","",""];
};
