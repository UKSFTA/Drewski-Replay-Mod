// Launcher back-blast. CfgAmmo >> ammo >> muzzleEffect names an SQF function
// ("BIS_fnc_effectFiredRocket" on MissileBase and RocketBase, weapons_f.pbo)
// that reads the live projectile, which replay deletes. The back-blast itself
// is a real cloudlet in data_f.pbo ParticleEffects: RocketBacksmokeRPG/NLAW.
BRP_launcherSmoke=true; BRP_lsActive=[]; BRP_lsWarned=false;
BRP_fnc_launcherSmoke={
    params ["_r"];
    if (!BRP_launcherSmoke || {isNil "BRP_fnc_missileClass"}) exitWith {};
    if (!((_r select 3) in ["shot","turretShot"])) exitWith {};
    private _ammo=[_r] call BRP_fnc_missileClass;
    if (_ammo=="") exitWith {};
    private _cfg=configFile >> "CfgAmmo" >> _ammo;
    if (!isClass _cfg) exitWith {};
    // A launcher round: its simulation carries the back-blast, or its ammo
    // declares the rocket muzzle function.
    private _sim=toLower getText (_cfg >> "simulation");
    if (!(_sim in ["shotmissile","shotrocket","shotshell"]) && {getText (_cfg >> "muzzleEffect")!="BIS_fnc_effectFiredRocket"}) exitWith {};
    if (count BRP_lsActive>=32) exitWith {};
    private _class=if ((toLower _ammo) find "nlaw">=0) then {"RocketBacksmokeNLAW"} else {"RocketBacksmokeRPG"};
    if (!isClass (configFile >> "CfgCloudlets" >> _class)) exitWith {
        if (!BRP_lsWarned) then {BRP_lsWarned=true; diag_log format ["DREWSKI_LAUNCHER_SMOKE|missing=%1",_class];};
    };
    private _pos=[_r select 5] call BRP_fnc_worldPosition;
    private _ps="#particlesource" createVehicleLocal (ASLToAGL _pos);
    if (isNull _ps) exitWith {};
    private _velocity=_r param [6,[]];
    if (count _velocity==3 && {vectorMagnitude _velocity>0.01}) then {
        private _dir=vectorNormalized _velocity;
        _ps setVectorDirAndUp [_dir,[_dir] call BRP_fnc_missileUp];
    };
    _ps setParticleClass _class;
    _ps setParticleFire [0,0,0];
    // The cloudlet lives four seconds; one puff is enough for a back-blast.
    BRP_lsActive pushBack diag_tickTime+1;
    BRP_fxTransient pushBack [_ps,diag_tickTime+1];
};
BRP_fnc_launcherSmokeFrame={
    BRP_lsActive=BRP_lsActive select {_x>diag_tickTime};
};
BRP_fnc_clearLauncherSmoke={
    BRP_lsActive=[];
};
