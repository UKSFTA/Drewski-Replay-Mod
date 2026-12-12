// V4.5 diagnostic build: set false to disable profiling.
BRV44_profile=false;
// Native local physics on a disposable visual proxy. The replay actor remains alive.
DR365_falls=createHashMapFromArray (parseSimpleArray loadFile "replay\fall-cues.sqf");
BRV41_proxies=createHashMap;
BRV45_fnc_proxyVisible={
    params ["_id"];
    private _e=BRV41_proxies getOrDefault [_id,[]];
    count _e>0 && {count (_e param [11,[]])==0}
};
BRV45_fnc_verifyIdentity={
    params ["_o"];
    private _wanted=_o getVariable ["BRP_face",""];
    if (_wanted!="" && {face _o!=_wanted}) then {_o setFace _wanted};
    private _voice=_o getVariable ["BRP_speaker",""];
    if (_voice!="" && {speaker _o!=_voice}) then {_o setSpeaker _voice};
};
// Snapshot before createUnit: class init handlers may randomize the new unit.
BRV44_fnc_appearance={
    params ["_proxy","_look"];
    _look params ["_loadout","_face","_speaker","_name","_glasses","_textures","_materials","_weapon"];
    _proxy setUnitLoadout [_loadout,false];
    _proxy setFace _face; _proxy setSpeaker _speaker; _proxy setName _name;
    removeGoggles _proxy;
    if (_glasses!="") then {_proxy addGoggles _glasses};
    {_proxy setObjectTexture [_forEachIndex,_x]} forEach _textures;
    {_proxy setObjectMaterial [_forEachIndex,_x]} forEach _materials;
    if (_weapon!="") then {_proxy selectWeapon _weapon};
};
BRV44_fnc_support={
    params ["_pos","_proxy","_actor"];
    private _top=_pos vectorAdd [0,0,0.65];
    private _bottom=_pos vectorAdd [0,0,-1.2];
    private _hits=lineIntersectsSurfaces [_top,_bottom,_proxy,_actor,true,8,"GEOM","NONE"];
    private _z=getTerrainHeightASL _pos;
    {if (((_x select 1) select 2)>0.45 && {((_x select 0) select 2)<=(_pos select 2)+0.35}) then {_z=_z max ((_x select 0) select 2)}} forEach _hits;
    _z
};
BRV41_fnc_removeFall={
    params ["_id"];
    private _entry=BRV41_proxies getOrDefault [_id,[]];
    if (count _entry==0) exitWith {};
    _entry params ["_actor","_proxy"];
    deleteVehicle _proxy;
    if (!isNull _actor) then {_actor setVariable ["BRV43_visual",objNull];};
    if (!isNull _actor) then {_actor hideObject (_actor getVariable ["BRP_recordedHidden",false]); _actor setVariable ["BRP_poseTime",-1]; _actor setVariable ["BRV42_hiddenPosition",[]];};
    BRV41_proxies deleteAt _id;
    BR90_labelsDue=-1;
};
// Keep the native corpse for the entire recorded down/dead interval.
// Freeze only after a conservative settling test; never replace its pose on a timer.
BRV41_fnc_fallCleanup={
    {
        private _id=_x;
        private _entry=BRV41_proxies get _id;
        _entry params ["_actor","_proxy","_start","_end","_last","_born","_quiet","_settled","_next","_anchor"];
        private _down=(_actor getVariable ["BRP_dead",false]) || {_actor getVariable ["BRV42_down",false]};
        if (!BRP_playing || {BRP_rate!=1} || {isNull _actor} || {isNull _proxy} || {BRP_time<_last} || {BRP_loading && {!BRP_streaming}} || {!_down} || {!isNull objectParent _actor} || {_actor getVariable ["BRP_recordedHidden",false]}) then {
            [_id] call BRV41_fnc_removeFall;
        } else {
            _entry set [4,BRP_time];
            private _pending=_entry param [11,[]];
            if (count _pending>0) then {
                if (BRP_playing && {diag_frameNo>=(_pending select 1)}) then {
                    [_proxy,_pending select 0] call BRV44_fnc_appearance;
                    _proxy setPosWorld (_pending select 2);
                    _proxy setVectorDirAndUp (_pending select 3);
                    _proxy switchMove (_pending select 4);
                    _proxy enableSimulation true; _proxy allowDamage true;
                    _proxy setDamage 1;
                    // Enforce eyewear once more after death event handlers.
                    removeGoggles _proxy;
                    private _g=(_pending select 0) select 4;
                    if (_g!="") then {_proxy addGoggles _g};
                    _proxy setFace ((_pending select 0) select 1);
                    _actor hideObject true;
                    _proxy hideObject false;
                    _actor setVariable ["BRV43_visual",_proxy];
                    BR90_labelsDue=-1;
                    _entry set [11,[]]; _entry set [5,diag_tickTime];
                    _entry set [12,diag_tickTime+1];
                };
                if (count (_entry select 11)>0) then {continue};
            };
            private _run=BRP_playing && {!_settled} && {!(_actor getVariable ["BR102_asleep",false])};
            if (simulationEnabled _proxy != _run) then {_proxy enableSimulation _run};
            if (_run && {diag_tickTime>=_next}) then {
                _entry set [8,diag_tickTime+0.25];
                private _pos=getPosWorld _proxy;
                // Detect crossing a previously observed supporting surface, not just terrain.
                private _oldSupport=_entry param [13,-1e9];
                private _safe=_entry param [14,_anchor];
                private _ground=getTerrainHeightASL _pos;
                private _crossed=(_pos select 2)<_ground-0.35 || {(_pos distance2D _safe)<0.8 && {(_pos select 2)<_oldSupport-0.45}};
                if (_crossed) then {
                    private _restore=+_safe;
                    _restore set [2,(_restore select 2) max (_ground+0.15)];
                    _proxy setPosWorld _restore; _proxy setVelocity [0,0,0];
                    _proxy enableSimulation false; _entry set [7,true];
                    _entry set [9,_restore];
                    continue;
                };
                private _support=[_pos,_proxy,_actor] call BRV44_fnc_support;
                _entry set [13,_support]; _entry set [14,+_pos];
                if (diag_tickTime<(_entry param [12,0])) then {
                    private _look=_entry select 15;
                    if (goggles _proxy!=(_look select 4)) then {removeGoggles _proxy; if ((_look select 4)!="") then {_proxy addGoggles (_look select 4)}};
                    if (face _proxy!=(_look select 1)) then {_proxy setFace (_look select 1)};
                };
                if (diag_tickTime-_born>5 && {vectorMagnitude velocity _proxy<0.035} && {_pos distance _anchor<0.025}) then {
                    _quiet=_quiet+1;
                } else {_quiet=0};
                _entry set [6,_quiet]; _entry set [9,_pos];
                if (_quiet>=8 && {missionNamespace getVariable ["BRV42_freezeSettled",true]}) then {_entry set [7,true]; _proxy enableSimulation false};
            };
        };
    } forEach keys BRV41_proxies;
};
DR_fnc_timedFall={
    params ["_actor","_id","_a","_b","_f"];
    private _cues=DR365_falls get _id;
    if (isNil "_cues" || {!isNull objectParent _actor}) exitWith {false};
    private _i=[_cues,BRP_time] call BR116_fnc_lastRow;
    if (_i<0) exitWith {false};
    (_cues select _i) params ["_start","_end","_duration","_from","_ground","_handoff",["_kind",""]];
    if (_kind=="recovery" || {BRP_time>=_end}) exitWith {false};
    if (!BRP_playing && {_actor getVariable ["DR365_pauseStamp",-1]!=BRP_time}) then {
        _actor setVariable ["DR365_pauseStamp",BRP_time];
        _actor setVariable ["DR365_warmUntil",diag_frameNo+3];
    };
    private _age=BRP_time-_start;
    private _u=(_age/_duration) min 1;
    private _w=_u*_u*(3-2*_u);
    private _out=if (_handoff<=0) then {1} else {((_end-BRP_time)/_handoff) min 1};
    _out=_out*_out*(3-2*_out);
    private _states=configFile >> (_actor getVariable ["BRP_moves","CfgMovesMaleSdr"]) >> "States";
    if (!isClass (_states >> _ground)) then {_ground="UnconsciousReviveDefault"};
    if (_out<1 || {_u<1 && {!isClass (_states >> _from)}}) then {
        [_actor,_a,_b,_f] call BRP_fnc_animate;
    };
    _actor setAnimSpeedCoef 0;
    if (_u<1 && {isClass (_states >> _from)}) then {
        // Recover the departure phase from the recorded animation track even on a seek.
        private _phase=0;
        private _g=floor ((_start-1)/240000);
        if (_g>=0 && {_g<BRP_bakeGroups}) then {
            [_g] call BR117_fnc_loadMoves;
            private _pair=(BR117_pages get _g) getOrDefault [_id,[]];
            if (count _pair>0) then {
                private _moves=_pair select 0;
                private _mi=[_moves,_start-1] call BR116_fnc_lastRow;
                if (_mi>=0) then {_phase=[_moves select _mi,_start-1] call BR116_fnc_nativePhase};
            };
        };
        _actor switchMove [_from,_phase,_out,false];
    };
    _actor switchMove [_ground,0,_w*_out,false];
    if (_out>0.99) then {_actor switchGesture ["",0,1,false]};
    true
};


DR365_fnc_fallPose={
    params ["_actor","_id","_a","_b","_f"];
    if (!isNil {BRV41_proxies get _id}) exitWith {true};
    if (!BRP_playing || {BRP_loading} || {!isNull objectParent _actor} || {_actor getVariable ["BRP_recordedHidden",false]}) exitWith {false};
    private _cues=DR365_falls get _id;
    if (isNil "_cues") exitWith {false};
    private _i=[_cues,BRP_time] call BR116_fnc_lastRow;
    if (_i<0) exitWith {false};
    (_cues select _i) params ["_start","_end","_duration","_from","_ground","_handoff",["_kind",""]];
    private _age=BRP_time-_start;
    // Never launch a fresh fall when seeking into an already downed actor.
    if (!((_actor getVariable ["BRP_dead",false]) || {_actor getVariable ["BRV42_down",false]}) || {_kind=="recovery"} || {_age>250} || {_actor getVariable ["BRV41_fallStamp",-1]==_start} || {(_actor getVariable ["BRP_poseTime",-1])<0} || {(_actor getVariable ["BRP_poseTime",-1])>=_start}) exitWith {false};
    _actor setVariable ["BRV41_fallStamp",_start];
    [_actor] call BRV45_fnc_verifyIdentity;
    private _look=[getUnitLoadout _actor,face _actor,speaker _actor,name _actor,goggles _actor,getObjectTextures _actor,getObjectMaterials _actor,currentWeapon _actor];
    private _pos=getPosWorld _actor;
    private _orientation=[vectorDir _actor,vectorUp _actor];
    private _proxy=(group _actor) createUnit [typeOf _actor,ASLToAGL getPosASL _actor,[],0,"CAN_COLLIDE"];
    if (isNull _proxy) exitWith {false};
    _proxy hideObject true; _proxy allowDamage false;
    _proxy disableAI "ALL"; _proxy enableAI "ANIM"; _proxy setCaptive true;
    _proxy enableSimulation false;
    [_proxy,_look] call BRV44_fnc_appearance;
    _proxy setPosWorld _pos;
    _proxy setVectorDirAndUp _orientation;
    _proxy disableCollisionWith _actor;
    _proxy setAnimSpeedCoef 1;
    // Keep the original visible and frozen until the proxy is ready.
    _actor setVariable ["BRV43_visual",objNull];
    _actor enableSimulation false; _actor setVariable ["BRP_simActive",false];
    private _support=[_pos,_proxy,_actor] call BRV44_fnc_support;
    BRV41_proxies set [_id,[_actor,_proxy,_start,_end,BRP_time,diag_tickTime,0,false,diag_tickTime+0.25,_pos,[],[_look,diag_frameNo+2,_pos,_orientation,_from],0,_support,_pos,_look]];
    true
};

BRP_fnc_payload = {params ["_ref"]; BRP_payloads getOrDefault [_ref,[]]};
// Chunk unload, seek and despawn release objects here instead of deleting them.
// The key is the spawn class, so a released object only returns to its own class.
BRP_poolObjects=createHashMap; BRP_poolSize=0;
BRP_poolCreated=0; BRP_poolReused=0; BRP_poolReleased=0;
BRP_poolLogDue=0;
BRP_poolSizeLimit=96; BRP_poolClassLimit=8;
// Off the map, below the world; no range cull, camera or effects pass reaches it.
BRP_poolPark=[0,0,-5000];
// Every variable the replay sets on an actor or vehicle proxy. Release removes all
// of them, so a reused object is as blank as a newly created one.
BRP_poolVariables=[
    "BRP_animation","BRP_animationStart","BRP_appliedAnimation","BRP_appliedPhases","BRP_aimTarget",
    "BRP_blastProtectionUntil","BRP_bottom","BRP_brakeSaved","BRP_brakeSupported","BRP_carPathReady",
    "BRP_chute","BRP_dead","BRP_destructionFX","BRP_destructionPlayed","BRP_drive",
    "BRP_driverAimDisabled","BRP_engineSource","BRP_face","BRP_gesture","BRP_gesturePose",
    "BRP_gestureStart","BRP_headOverride","BRP_id","BRP_lastBodyPhase","BRP_lights",
    "BRP_lightOpen","BRP_loadoutKey","BRP_loggedChunk","BRP_magazineAttempt","BRP_magazineHidden",
    "BRP_moves","BRP_nativeClock","BRP_nativePower","BRP_nativeShots","BRP_nativeTransition",
    "BRP_navForce","BRP_navIds","BRP_navNext","BRP_navSync","BRP_nvgPosition",
    "BRP_originOffset","BRP_panel","BRP_panelName","BRP_phaseHandoff","BRP_poseProbe",
    "BRP_poseTime","BRP_positionAimReady","BRP_powerAI","BRP_powerDriver","BRP_powerHelper",
    "BRP_powerNext","BRP_powerOrderNext","BRP_powerStamp","BRP_powerStatus","BRP_powerTransform",
    "BRP_recordedEngine","BRP_recordedHidden","BRP_recordedWeaponDirection","BRP_replayVelocity",
    "BRP_seat","BRP_shotFrame","BRP_simActive","BRP_soundOnly","BRP_speaker",
    "BRP_turretActiveUntil","BRP_turretMarker","BRP_turretReady","BRP_turretRefresh","BRP_vehicleCurve",
    "BRP_vehicleFilterState","BRP_vehiclePose","BRP_vehicleVisual","BRP_weaponRequest","BRP_wreckRetry",
    "BRD_lastShotTime","BRD_fireCue","BRD_muzzleSample","BRD_recentImpact",
    "BRV41_fallStamp","BRV42_down","BRV42_hiddenPosition","BRV43_visual","BRV45_identityDue",
    "BRV45_identityUntil","BRV45_transform","BRV45_transformDue","BRV46_aimSlot","BRV46_poseSignature",
    "BR102_proxy","BR102_asleep","BR102_detailSlot","DR365_warmUntil","DR365_pauseStamp",
    "BR89_firedFrame","BR89_lit","BR89_lastBeam","BR89_beaconOffset","BR89_loadRequest",
    "BR87_locked","BR87_burst","BR87_weaponPaths","BR87_axes","BR103_poseSample",
    "BR103_fullPose","BR112_nextStance","BR109_doorUntil","BR96_controller","BR96_before",
    "C2_searchlightOn","C2_patrolLightsOn","C2_lightsUntil","C2A_longBeams","C2_searchlightOffset",
    "C2_longBeamTuned","C2_beamMounts","C2_beamMountName","C2_policeHeadlightMounts","C2_policeBeamStates",
    "C2_modelBeamAxis"
];
BRP_fnc_poolClear={
    {
        {deleteVehicle _x} forEach _y;
    } forEach BRP_poolObjects;
    BRP_poolObjects=createHashMap; BRP_poolSize=0;
    BRP_poolCreated=0; BRP_poolReused=0; BRP_poolReleased=0;
    BRP_poolLogDue=0;
};
// Park a released object. Returns false when the object must be deleted instead.
BRP_fnc_poolRelease={
    params ["_o"];
    if (isNull _o || {isSimpleObject _o}) exitWith {false};
    if (!(missionNamespace getVariable ["BRP_pool",true])) exitWith {false};
    private _class=typeOf _o;
    if (_class=="") exitWith {false};
    if (!(_o isKindOf "CAManBase")) then {[_o] call BRP_fnc_stopPowertrain;} else {[_o] call BRP_fnc_releasePowerDriver;};
    [_o] call BRP_fnc_stopEngineAudio;
    if (_o isKindOf "CAManBase") then {[_o] call BRP_fnc_releaseTurretPose;};
    {_o setVariable [_x,nil];} forEach BRP_poolVariables;
    _o enableSimulation false;
    _o hideObject true;
    _o allowDamage false;
    _o setVelocity [0,0,0];
    _o setPosASL BRP_poolPark;
    if (_o isKindOf "CAManBase") then {_o setCaptive true;};
    // Event handlers stay attached; nothing on the object is removed or re-added.
    private _bucket=BRP_poolObjects getOrDefault [_class,[]];
    if (BRP_poolSize>=BRP_poolSizeLimit || {count _bucket>=BRP_poolClassLimit}) exitWith {false};
    _bucket pushBack _o;
    BRP_poolObjects set [_class,_bucket];
    BRP_poolSize=BRP_poolSize+1; BRP_poolReleased=BRP_poolReleased+1;
    true
};
// Take a parked object of the requested class, or return objNull to create one.
BRP_fnc_poolAcquire={
    params ["_class","_pos"];
    private _bucket=BRP_poolObjects getOrDefault [_class,[]];
    if (count _bucket==0) exitWith {objNull};
    private _o=_bucket deleteAt (count _bucket-1);
    BRP_poolObjects set [_class,_bucket];
    BRP_poolSize=BRP_poolSize-1; BRP_poolReused=BRP_poolReused+1;
    _o hideObject false;
    _o enableSimulation true;
    _o allowDamage false;
    _o setVelocity [0,0,0];
    if (!isNull objectParent _o) then {moveOut _o;};
    if (!isNull attachedTo _o) then {detach _o;};
    _o setPosASL _pos;
    _o
};
BRP_fnc_manHandlers={
    params ["_o"];
    _o addEventHandler ["FiredMan", {
            params ["_unit","_weapon","_muzzle","_mode","_ammo","_mag","_projectile"];
            if (!isNull objectParent _unit && {_weapon in ((vehicle _unit) weaponsTurret ((vehicle _unit) unitTurret _unit))}) exitWith {};
            // Replay-only puppets: preserve native muzzle/sound, remove the projectile immediately.
            _unit setVariable ["BRD_lastShotTime",BRP_time];
            // Measure the real native shot origin in a weapon-oriented basis.
            // Only plausible samples enable the occasional reverse muzzle camera.
            if (!isNull _projectile) then {
                private _d=vectorNormalized (_unit weaponDirection _weapon);
                private _r=vectorNormalized (_d vectorCrossProduct [0,0,1]); private _up=_r vectorCrossProduct _d;
                private _hand=_unit modelToWorldVisualWorld (_unit selectionPosition "righthand");
                private _delta=(getPosASL _projectile) vectorDiff _hand;
                _unit setVariable ["BRD_fireCue",[BRP_time,getPosASL _projectile,_d]];
                private _length=_delta vectorDotProduct _d;
                if (_length>0.1 && {_length<2} && {vectorMagnitude _delta<2.2} && {vectorMagnitude _r>0.5}) then {
                    _unit setVariable ["BRD_muzzleSample",[_weapon,_length,_delta vectorDotProduct _r,_delta vectorDotProduct _up]];
                };
            };
            deleteVehicle _projectile;
            _unit setVariable ["BRP_nativeShots",1+(_unit getVariable ["BRP_nativeShots",0])];
            _unit setAmmo [_weapon,10000];
            _unit disableAI "FIREWEAPON";
        }];
};
BRP_fnc_vehicleHandlers={
    params ["_o"];
    _o addEventHandler ["Fired",{
            private _p=_this select 6;
            private _cfg=configFile >> "CfgAmmo" >> (_this select 4);
            if (toLower getText (_cfg >> "simulation")=="shotcm" && {count BRP_fxTransient<120}) then {
                BRP_fxTransient pushBack [_p,diag_tickTime+(getNumber (_cfg >> "timeToLive") max 1)];
            } else {deleteVehicle _p};
            (_this select 0) setVariable ["BR89_firedFrame",diag_frameNo];
        }];
};
BRP_fnc_destroyActor = {
    params ["_id"];
    [_id] call BRV41_fnc_removeFall;
    private _o = BRP_actors getOrDefault [_id,objNull];
    if (!isNull _o) then {
        if (!(_o isKindOf "CAManBase")) then {[_o] call BRP_fnc_stopPowertrain;} else {[_o] call BRP_fnc_releasePowerDriver;};
        [_o] call BRP_fnc_stopEngineAudio;
        [_o] call BRP_fnc_deleteWreckVisual;
        if (_o isKindOf "CAManBase") then {[_o] call BRP_fnc_releaseTurretPose;};
        deleteVehicle (_o getVariable ["BRP_aimTarget",objNull]);
        if (_o isKindOf "CAManBase") then {moveOut _o;}; if (!isNull attachedTo _o) then {detach _o;};
        // A released object waits in the pool; only an unpooled object is deleted.
        if (!([_o] call BRP_fnc_poolRelease)) then {deleteVehicle _o;};
    };
    BRP_actors deleteAt _id; BRP_renderOrder=nil;
};
BRP_fnc_createActor = {
    params ["_id"];
    if (!isNull (BRP_actors getOrDefault [_id,objNull])) exitWith {};
    private _c = BRP_context getOrDefault [_id,[]];
    if (count _c != 6 || {count (_c select 1) == 0}) exitWith {};
    // Never fabricate a position at BRP_origin for an entity whose samples were lost.
    if (isNil "BRP_actorIssues") then {BRP_actorIssues=createHashMap;};
    private _issue=BRP_actorIssues getOrDefault [_id,[false,0]];
    if (count (_c select 2)==0) exitWith {
        if !(_issue select 0) then {diag_log format ["Drewski Replay Mod waiting for recorded position: id=%1 class=%2",_id,(_c select 1) select 3]; _issue set [0,true]; BRP_actorIssues set [_id,_issue];};
    };
    if (diag_tickTime<(_issue select 1)) exitWith {};
    private _def = _c select 1;
    private _class = _def select 3;
    private _man = (_def select 5) == 0;
    private _known = isClass (configFile >> "CfgVehicles" >> _class);
    private _model = if (_known) then {getText (configFile >> "CfgVehicles" >> _class >> "model")} else {""};
    private _pose = _c select 2;
    private _pos = [_pose select 3] call BRP_fnc_worldPosition;
    private _o = objNull;
    // A known class reuses a parked object of the same spawn class. A substitute
    // model is not a config class, so it is never pooled.
    private _steerClass = "BR118_" + _class;
    private _recordedSteering = !_man && {isClass (configFile >> "CfgVehicles" >> _steerClass)};
    private _spawnClass = if (_recordedSteering) then {_steerClass} else {_class};
    if (_known && {missionNamespace getVariable ["BRP_pool",true]}) then {_o = [_spawnClass,_pos] call BRP_fnc_poolAcquire;};
    private _fresh = isNull _o;
    if (_fresh) then {BRP_poolCreated=BRP_poolCreated+1;};
    if (_known && {_man}) then {
        private _side = ((_def select 6) - 1) max 0 min 3;
        if (_fresh) then {_o = (BRP_groups select _side) createUnit [_class,ASLToAGL _pos,[],0,"CAN_COLLIDE"];};
        _o disableAI "ALL"; _o enableAI "ANIM"; _o enableAI "WEAPONAIM"; _o enableStamina false;
        _o setAnimSpeedCoef 0;
        _o setCaptive true; _o enableReload false;
        // A reused object keeps the handlers it registered when it was created.
        if (_fresh) then {[_o] call BRP_fnc_manHandlers;};
    };
    if (_known && {!_man}) then {
        if (_fresh) then {
            _o = createVehicleLocal [_spawnClass,ASLToAGL _pos,[],0,"CAN_COLLIDE"];
            [_o] call BRP_fnc_vehicleHandlers;
        };
        if (_recordedSteering) then {
            _o setVariable ["BR118_steerChannels",getArray ((configOf _o) >> "BR118_steerChannels")];
        };
        _o enableSimulation false;
        if (_o isKindOf "LandVehicle") then {[_o] call BRP_fnc_prepareEngineAudio;};
    };
    if (isNull _o) then {
        // A wrong soldier shows the wrong equipment and faction. Draw the recorded
        // model, then the neutral block, and log the substitution once per class.
        if (_model != "") then {_o = createSimpleObject [_model,_pos,true];};
        if (isNull _o) then {_o = createVehicleLocal ["Land_VR_Block_01_F",ASLToAGL _pos,[],0,"CAN_COLLIDE"];};
        if !(_class in BRP_missing) then {
            BRP_missing pushBack _class;
            diag_log format ["DREWSKI_FALLBACK|class=%1|model=%2",_class,if (_model=="") then {"none"} else {_model}];
        };
    };
    if (isNull _o) exitWith {
        if ((_issue select 1)==0) then {diag_log format ["Drewski Replay Mod actor creation failed id=%1 class=%2",_id,_class];};
        _issue set [1,diag_tickTime+5]; BRP_actorIssues set [_id,_issue];
    };
    _o allowDamage false; _o hideObject true;
    if (!isSimpleObject _o) then {_o setPosASL _pos;};
    _o setVariable ["BRP_id",_id];
    _o setVariable ["BRP_simActive",_man];
    BRP_actors set [_id,_o]; BRP_renderOrder=nil;
    // Recorded transforms own contacts; replay geometry must not push walking puppets.
    {
        if (_y!=_o && {(_y isKindOf "CAManBase")!=_man}) then {
            _o disableCollisionWith _y;
            private _visual=if (_man) then {_y getVariable ["BRP_vehicleVisual",objNull]} else {_o getVariable ["BRP_vehicleVisual",objNull]};
            private _person=if (_man) then {_o} else {_y};
            if (!isNull _visual) then {_person disableCollisionWith _visual;};
        };
    } forEach BRP_actors;
};
// Recorded optic remap for the BR103 family, keyed by lower-case recorded class.
// A position index selects the class to link: -1 keeps the original item, 0 mounts
// the raised variant and 1 the lowered variant on the native helmet proxy.
BRP_nvgVariants = createHashMapFromArray [
    ["jas_gpnvg18_tan", ["JAS_GPNVG18_Tan","BR103_JAS_Up","BR103_JAS_Down"]],
    ["br103_jas_up", ["JAS_GPNVG18_Tan","BR103_JAS_Up","BR103_JAS_Down"]],
    ["br103_jas_down", ["JAS_GPNVG18_Tan","BR103_JAS_Up","BR103_JAS_Down"]]
];
BRP_fnc_syncNVG = {
    params ["_o"];
    if (!alive _o) exitWith {};
    private _hmd = hmd _o;
    if (_hmd == "") exitWith {};
    private _position = _o getVariable ["BRP_nvgPosition",-1];
    // The BR103 variants mount the original mesh on the native helmet proxy.
    // An unknown sample returns ownership to the original item.
    private _variants = if (isClass (configFile >> "CfgPatches" >> "BR103_Goggles")) then {BRP_nvgVariants getOrDefault [toLower _hmd,[]]} else {[]};
    if (count _variants > 0) exitWith {
        private _wanted = _variants param [_position + 1,_hmd];
        if (_wanted != _hmd) then {_o linkItem _wanted;};
    };
    // Any other recorded optic links as recorded. The loadout restore normally
    // does this; relink only when that class is not already mounted.
    if (!(_hmd in assignedItems _o)) then {_o linkItem _hmd;};
    if (_position in [0,1] && {currentVisionMode _o != _position}) then {
        _o action [if (_position == 1) then {"NVGoggles"} else {"NVGogglesOff"},_o];
    };
};

BRP_fnc_visual = {
    params ["_id"];
    private _o = BRP_actors getOrDefault [_id,objNull]; if (isNull _o) exitWith {};
    private _c = BRP_context get _id;
    private _v = [(_c select 3) select 0] call BRP_fnc_payload;
    private _dead = _c select 5;
    if (count _v >= 23) then {
        _dead = _dead || {!(_v select 0)};
        _o setVariable ["BRP_recordedHidden",_v select 21];
        private _visual=_o getVariable ["BRP_vehicleVisual",objNull];
        _o hideObject ((_v select 21) || {!isNull _visual} || {[_id] call BRV45_fnc_proxyVisible});
        if (!isNull _visual) then {_visual hideObject (_v select 21);};
        if (_o isKindOf "CAManBase") then {
            private _face = _v param [25,""]; if (_face!="") then {
                if (_face!=(_o getVariable ["BRP_face",""])) then {_o setVariable ["BRV45_identityUntil",diag_tickTime+3]; _o setVariable ["BRV45_identityDue",0]};
                _o setVariable ["BRP_face",_face];
                if (face _o!=_face) then {_o setFace _face};
            };
            private _speaker = _v param [26,""]; if (_speaker!="" && {_speaker!=(_o getVariable ["BRP_speaker",""])}) then {_o setSpeaker _speaker; _o setVariable ["BRP_speaker",_speaker];};
            private _weapon = _v select 12;
            // A selection request is an animation trigger, not a harmless state setter.
            // Do not restart it on every visual snapshot while the weapon is coming out.
            if (_weapon!="" && {(_v select 10)<0}) then {
                private _request=_o getVariable ["BRP_weaponRequest",["",-1]];
                if ((_request select 0)!=_weapon) then {
                    _o setVariable ["BRP_weaponRequest",[_weapon,BRP_time]];
                    if (currentWeapon _o!=_weapon) then {_o selectWeapon _weapon;};
                };
            };
            _o setVariable ["BRP_nvgPosition",_v param [28,-1,[0]]];
            [_o] call BRP_fnc_syncNVG;
            private _lights=[_v select 15,_v select 16];
            if !(_lights isEqualTo (_o getVariable ["BRP_lights",[]])) then {
                _o action [if (_v select 15) then {"GunLightOn"} else {"GunLightOff"},_o];
                _o action [if (_v select 16) then {"IRLaserOn"} else {"IRLaserOff"},_o];
                _o setVariable ["BRP_lights",_lights];
            };
        } else {
            _o setVariable ["BRP_recordedEngine",(_v select 17) && {!_dead}];
            private _beam=_v param [28,[]];
            if (_beam isEqualType [] && {count _beam==4} && {!(_beam isEqualTo (_o getVariable ["BR89_lastBeam",[]]))}) then {
                ["alessio"] call BR89_fnc_startLampRig;
                _o setVariable ["BR89_lastBeam",+_beam];
                _o setVariable ["C2A_longBeams",_beam select 0];
                _o setVariable ["C2_lightsUntil",if (_beam select 1) then {0} else {1e10}];
                _o animate ["lamp1",_beam select 2,true]; _o animate ["lamp2",_beam select 3,true];
            };
            private _tag=_v param [27,[]];
            if (_tag isEqualType [] && {count _tag>=2}) then {
                if ((_tag select 0)==1) then {
                    ["patrol"] call BR89_fnc_startLampRig;
                    BR89_patrol=BR89_patrol-[objNull]; BR89_patrol pushBackUnique _o;
                    _o setVariable ["BR89_beaconOffset",(_tag param [2,0])/1000];
                    _o setVariable ["C2_patrolLightsOn",!_dead && {_tag select 1}];
                } else {
                    ["flood"] call BR89_fnc_startLampRig; ["guns"] call BR89_fnc_startLampRig;
                    BR89_helis=BR89_helis-[objNull]; BR89_helis pushBackUnique _o;
                    _o setVariable ["C2_searchlightOn",!_dead && {_tag select 1}];
                    _o setVariable ["BR89_lit",if (_dead) then {[]} else {_tag select 2}];
                };
            } else {
                _o setVariable ["C2_patrolLightsOn",false]; _o setVariable ["C2_searchlightOn",false]; _o setVariable ["BR89_lit",[]];
            };
            _o setPilotLight (!_dead && {_v select 18}); _o setCollisionLight (!_dead && {_v select 19});
        };
    } else {_o hideObject (!isNull (_o getVariable ["BRP_vehicleVisual",objNull]) || {[_id] call BRV45_fnc_proxyVisible});};
    if (_o isKindOf "CAManBase") then {
        private _anim = if (count _v >= 23) then {_v select 4} else {"AmovPercMstpSnonWnonDnon"};
        // Prefer the actual recorded pose, including modded incapacitation animations.
        if (_anim=="" && {_dead || {count _v>=23 && {_v select 5}}}) then {_anim="Unconscious";};
        private _moves = getText (configFile >> "CfgVehicles" >> typeOf _o >> "moves");
        if (_moves == "") then {_moves = "CfgMovesMaleSdr";};
        if (!isClass (configFile >> _moves >> "States" >> _anim)) then {
            _anim=if (_dead || {count _v>=23 && {_v select 5}}) then {"Unconscious"} else {"AmovPercMstpSnonWnonDnon"};
        };
        if (_anim!=(_o getVariable ["BRP_animation",""])) then {
            _o setVariable ["BRP_animation",_anim];
            _o setVariable ["BRP_animationStart",BRP_time];
        };
        private _gesture=_v param [24,""];
        if (_gesture!=(_o getVariable ["BRP_gesture",""])) then {_o setVariable ["BRP_gestureStart",BRP_time];};
        _o setVariable ["BRP_gesture",_gesture];
        _o setVariable ["BRP_moves",_moves];
    };
    // Fallback for old/partial captures with only visual death state.
    if (_dead && {(_c select 4)<0}) then {_c set [4,BRP_time];};
    if (!_dead) then {_c set [4,-1];};
    _o setVariable ["BRP_dead",_dead];
    _o setVariable ["BRV42_down",count _v>=23 && {(_v select 5) isEqualTo true || {(_v select 2)=="INCAPACITATED"}}];
};
BRP_fnc_loadout = {
    params ["_id"];
    private _o = BRP_actors getOrDefault [_id,objNull]; if (isNull _o || {!(_o isKindOf "CAManBase")}) exitWith {};
    private _c = BRP_context get _id;
    private _loadout = [(_c select 3) select 1] call BRP_fnc_payload;
    if (count _loadout == 10) then {
        // Ammunition changes must not rebuild a character's weapons during animation.
        // Inventory counts are irrelevant to presentation; class/attachment changes aren't.
        private _key=[];
        for "_slot" from 0 to 2 do {
            private _weapon=+(_loadout select _slot);
            {if (count _weapon>_x) then {private _mag=_weapon select _x; if (count _mag>0) then {_weapon set [_x,[_mag select 0]];};};} forEach [4,5];
            _key pushBack _weapon;
        };
        {_key pushBack ((_loadout select _x) param [0,""]);} forEach [3,4,5];
        _key append (_loadout select [6,4]);
        if !(_key isEqualTo (_o getVariable ["BRP_loadoutKey",[]])) then {
            [_o] call BRP_fnc_restoreMagazine;
            _o setVariable ["BRP_magazineAttempt",[]];
            _o setUnitLoadout [_loadout,true];
            [_o] call BRP_fnc_syncNVG;
            _o setVariable ["BRP_weaponRequest",["",-1]];
            _o setVariable ["BRP_loadoutKey",_key];
        };
    };
};
BRP_fnc_seat = {
    params ["_id"];
    private _o = BRP_actors getOrDefault [_id,objNull]; if (isNull _o || {!(_o isKindOf "CAManBase")}) exitWith {};
    private _c = BRP_context get _id;
    private _v = [(_c select 3) select 0] call BRP_fnc_payload;
    if (count _v < 23) exitWith {};
    private _parent = BRP_actors getOrDefault [_v select 10,objNull];
    if (isNull _parent) exitWith {
        [_o] call BRP_fnc_releaseTurretPose;
        [_o] call BRP_fnc_releasePowerDriver;
        if (!isNull objectParent _o) then {moveOut _o;};
        if (!isNull attachedTo _o) then {detach _o;};
        _o setVariable ["BRP_seat",""];
        _o setVariable ["BRP_chute",false];
        if (_o getVariable ["BRP_driverAimDisabled",false]) then {_o enableAI "WEAPONAIM"; _o setVariable ["BRP_driverAimDisabled",false];};
    };
    // Use the recorded parent immediately. Delaying it applied seated coordinates
    // to a standing world-space model, putting the actor on top of the vehicle.
    private _role = _v select 11;
    private _driver=toLower (_role param [0,"cargo"])=="driver";
    if (_driver!=(_o getVariable ["BRP_driverAimDisabled",false])) then {
        if (_driver) then {_o doWatch objNull; _o lookAt objNull; _o selectWeapon ""; _o setVariable ["BRP_weaponRequest",["",-1]]; _o disableAI "WEAPONAIM";} else {_o enableAI "WEAPONAIM";};
        _o setVariable ["BRP_driverAimDisabled",_driver];
    };
    private _seatKey = str [_v select 10,_role,_v param [23,-1]];
    if ((_o getVariable ["BRP_seat",""]) == _seatKey && {(objectParent _o == _parent) || {attachedTo _o == _parent}}) exitWith {};
    [_o] call BRP_fnc_releasePowerDriver;
    if (_driver) then {[_parent] call BRP_fnc_removePowerHelper;};
    [_o] call BRP_fnc_releaseTurretPose;
    moveOut _o;
    if (!isNull attachedTo _o) then {detach _o;};
    _o setVariable ["BRP_chute",false];
    // A parachute is not a cargo vehicle, so moveInCargo is refused. Attach the man to the
    // chute at his recorded offset instead, so he descends with it.
    if (_parent isKindOf "ParachuteBase") then {
        private _pose=_c select 2;
        private _offset=if (count _pose>3) then {_parent worldToModel ([_pose select 3] call BRP_fnc_worldPosition)} else {[0,0,-1.2]};
        if (vectorMagnitude _offset>20) then {_offset=[0,0,-1.2];};
        _o attachTo [_parent,_offset];
        _o setVariable ["BRP_chute",true];
    } else {
    switch (toLower (_role param [0,"cargo"])) do {
        case "driver": {_o moveInDriver _parent;};
        case "commander": {_o moveInCommander _parent;};
        case "gunner": {_o moveInGunner _parent;};
        case "turret": {_o moveInTurret [_parent,_role param [1,[]]];};
        default {private _index=_v param [23,-1]; if (_index >= 0) then {_o moveInCargo [_parent,_index];} else {_o moveInCargo _parent;};};
    };
    };
    private _actual=_parent unitTurret _o;
    if (count _actual>0 && {_actual select 0>=0}) then {[_parent,_actual,_v param [13,""]] call BR87_fnc_turretWeapon;};
    if (objectParent _o==_parent && {count _actual>0} && {_actual select 0>=0} && {_parent currentWeaponTurret _actual!=""}) then {[_o] call BRP_fnc_prepareTurretPose;};
    _o setVariable ["BRP_seat",_seatKey];
    _o switchGesture "";
    _o setVariable ["BRP_appliedAnimation",""];
};
// During seek, retain only the final environment; never force intermediate weather.
BRP_environmentPending=[];
BRP_fnc_environment = {
    params ["_ref"];
    private _v = [_ref] call BRP_fnc_payload;
    if (count _v != 8) exitWith {};
    BRP_recordedDate=+(_v select 0);
    BRP_environmentPending=+_v; BR91_recordedWeather=+_v;
    if (!BRP_loading) then {[false] call BRP_fnc_applyEnvironment;};
};
// Another system in the mission can replace a value this replay applied. Its
// own weather cycle calls setWind on a timer, and the replacement then holds
// for the rest of the replay because the recorded vector has not changed.
// Keep the applied target for each weather value and reassert a value only
// when the engine no longer holds it. One comparison a second is enough:
// weather moves slower than that, and a per-frame force would trade a wrong
// value for a stutter.
BRP_envTarget=createHashMap;
BRP_envSettle=createHashMap;
// The engine reports wind through its own model: a forced vector comes back
// scaled and shifted by gusts. Wind is compared against the reading taken
// after the apply, never against the vector handed to setWind, or the
// watchdog would fight the model instead of another system's override.
BRP_envBase=createHashMap;
BRP_envDue=0;
BRP_envLogDue=0;
BRP_envLogCount=0;
BRP_envLogName=""; BRP_envLogApplied=""; BRP_envLogEngine="";
BRP_envExplained=false;
BRP_envTolerance=0.01;
BRP_envWindTolerance=0.5;
// A difference this large is another system replacing the wind. The engine's
// own weather model wanders with gusts by about a tenth of the vector, and a
// recording that changes the wind every second makes the engine lag by about as
// much again. A replacement is far larger, so the two are told apart by size:
// any difference is put back, and only a large one is reported.
BRP_envWindReport=1.5;

BRP_fnc_envText={
    params ["_value"];
    if (_value isEqualType []) then {
        format ["%1,%2",[_value select 0] call BRP_fnc_envText,[_value select 1] call BRP_fnc_envText]
    } else {
        if (abs _value<0.0005) then {"0"} else {str (round (_value*1000)/1000)}
    };
};
BRP_fnc_envApplied={
    params ["_name","_value","_transition"];
    BRP_envTarget set [_name,_value];
    // A setter eases toward its target over the stated transition. Do not
    // compare that value until the ease has finished.
    BRP_envSettle set [_name,diag_tickTime+(_transition max 0)+1];
    // The wind reading lags the apply, so its reference is taken again.
    if (_name=="wind") then {BRP_envBase deleteAt _name;};
};
BRP_fnc_applyEnvironment = {
    params [["_snap",false]];
    private _v=BRP_environmentPending;
    if (count _v!=8) exitWith {};
    if (!BRP_lightOverride && {!(BRP_recordedDate isEqualTo (missionNamespace getVariable ["BRP_date",[]]))}) then {setDate BRP_recordedDate; BRP_date=+BRP_recordedDate;};
    if (count BR91_weatherOverride==3) then {
        _v=+_v;
        _v set [2,1000*(BR91_weatherOverride select 0)];
        _v set [4,1000*(BR91_weatherOverride select 1)];
        _v set [3,BR91_weatherOverride select 2];
    };
    if (isMultiplayer && {!isServer}) then {
        private _date=if (BRP_lightOverride) then {BRP_lightDate} else {BRP_recordedDate};
        private _sky=[_date,(_v select 2)/1000,(_v select 4)/1000,_v select 3,_v select 5,(_v select 6)/1000,(_v select 7)/1000,_snap];
        [0,0,_sky] remoteExecCall ["BR102_fnc_viewerSettings",2];
    };
    private _seconds=if (_snap) then {0} else {5};
    if (_snap || {(_v select 2)!=(missionNamespace getVariable ["BRP_overcast",-1])}) then {
        _seconds setOvercast ((_v select 2)/1000);
        BRP_overcast=_v select 2;
        ["overcast",(_v select 2)/1000,_seconds] call BRP_fnc_envApplied;
    };
    // A force is allowed only once after an explicit seek/initial load.
    if (_snap) then {forceWeatherChange; diag_log format ["Drewski Replay Mod weather snap t=%1",BRP_time];};
    private _weather=_v select [3,5];
    if (_snap || {!(_weather isEqualTo (missionNamespace getVariable ["BRP_weather",[]]))}) then {
        _seconds setFog (_v select 3); _seconds setRain ((_v select 4)/1000);
        private _wind = _v select 5; setWind [_wind select 0,_wind select 1,true];
        _seconds setWaves ((_v select 6)/1000); _seconds setLightnings ((_v select 7)/1000);
        BRP_weather=+_weather;
        ["fog",(if ((_v select 3) isEqualType []) then {+(_v select 3)} else {[_v select 3]}),_seconds] call BRP_fnc_envApplied;
        ["rain",(_v select 4)/1000,_seconds] call BRP_fnc_envApplied;
        ["wind",[_wind select 0,_wind select 1],0] call BRP_fnc_envApplied;
        ["waves",(_v select 6)/1000,_seconds] call BRP_fnc_envApplied;
        ["lightnings",(_v select 7)/1000,_seconds] call BRP_fnc_envApplied;
    };
};
BRP_fnc_environmentFrame = {
    if (BRP_loading || {diag_tickTime<BRP_envDue} || {count BRP_envTarget==0}) exitWith {};
    BRP_envDue=diag_tickTime+1;
    private _now=diag_tickTime;
    {
        _x params ["_name","_engine","_tolerance"];
        if (!(_name in BRP_envTarget) || {_now<(BRP_envSettle getOrDefault [_name,0])}) exitWith {};
        private _target=BRP_envTarget get _name;
        private _differ=false; private _applied=_target; private _shown=_engine;
        private _report=true;
        if (_name=="wind") then {
            _engine=[_engine select 0,_engine select 1];
            _shown=_engine;
            if (!("wind" in BRP_envBase)) then {
                // First look after an apply: the engine's own reading is the
                // reference, so its wind model is not mistaken for a change.
                BRP_envBase set ["wind",_engine];
            } else {
                private _base=BRP_envBase get "wind";
                private _shift=sqrt ((((_engine select 0)-(_base select 0))^2)+(((_engine select 1)-(_base select 1))^2));
                _differ=_shift>_tolerance;
                // Only a large difference is another system: the engine's own
                // model and its lag after a recorded change are far smaller.
                if (_differ && {_shift<=(BRP_envWindReport max (0.6*(sqrt (((_base select 0)^2)+((_base select 1)^2)))) )}) then {_report=false;};
            };
        } else {
            if (_name=="fog") then {
                // fogParams is [value, decay, base]. A target recorded as a
                // plain number keeps the engine's own decay and base, so
                // compare and reassert the value alone.
                _differ=abs ((_engine select 0)-(_target select 0))>_tolerance;
                if (count _target>2) then {
                    _differ=_differ || {abs ((_engine select 1)-(_target select 1))>_tolerance}
                        || {abs ((_engine select 2)-(_target select 2))>_tolerance};
                    _applied=+_target;
                    _shown=[_engine select 0,_engine select 1,_engine select 2];
                } else {
                    _applied=_target select 0;
                    _shown=_engine select 0;
                };
            } else {
                _differ=abs (_engine-_target)>_tolerance;
            };
        };
        if (!_differ) exitWith {};
        switch (_name) do {
            case "wind": {setWind [_applied select 0,_applied select 1,true];};
            case "fog": {0 setFog _applied;};
            case "overcast": {0 setOvercast _applied;};
            case "rain": {0 setRain _applied;};
            case "waves": {0 setWaves _applied;};
            case "lightnings": {0 setLightnings _applied;};
        };
        BRP_envSettle set [_name,_now+1];
        // Rebase the wind at the next pass, after the reassert takes effect.
        if (_name=="wind") then {BRP_envBase deleteAt _name;};
        if (!_report) exitWith {};
        BRP_envLogCount=BRP_envLogCount+1;
        if (BRP_envLogName=="") then {
            BRP_envLogName=_name;
            BRP_envLogApplied=[_applied] call BRP_fnc_envText;
            BRP_envLogEngine=[_shown] call BRP_fnc_envText;
        };
    } forEach [
        ["wind",wind,BRP_envWindTolerance],
        ["overcast",overcast,BRP_envTolerance],
        ["fog",fogParams,BRP_envTolerance],
        ["rain",rain,BRP_envTolerance],
        ["waves",waves,BRP_envTolerance],
        ["lightnings",lightnings,BRP_envTolerance]
    ];
    // One line per 30 seconds of drift, and one explanation before the first.
    if (BRP_envLogName!="" && {_now>=BRP_envLogDue}) then {
        if (!BRP_envExplained) then {
            BRP_envExplained=true;
            diag_log "DREWSKI_ENV|note=another system in this mission changed the environment; the viewer now reasserts the recorded values";
        };
        diag_log format ["DREWSKI_ENV|drift=%1|applied=%2|engine=%3|count=%4",BRP_envLogName,BRP_envLogApplied,BRP_envLogEngine,BRP_envLogCount];
        BRP_envLogDue=_now+30;
        BRP_envLogName=""; BRP_envLogApplied=""; BRP_envLogEngine=""; BRP_envLogCount=0;
    };
};
BRP_fnc_renderActors = {
    call BRP_fnc_environmentFrame;
    private _profile=missionNamespace getVariable ["BRV44_profile",false];
    // One pool line every 30 seconds of playback, and none while the pool is off.
    if (BRP_playing && {diag_tickTime>=BRP_poolLogDue}) then {
        BRP_poolLogDue=diag_tickTime+30;
        if (missionNamespace getVariable ["BRP_pool",true]) then {
            diag_log format ["DREWSKI_POOL|created=%1|reused=%2|released=%3|pooled=%4",BRP_poolCreated,BRP_poolReused,BRP_poolReleased,BRP_poolSize];
        };
    };
    private _t0=diag_tickTime;
    private _t1=diag_tickTime;
    call BRV41_fnc_fallCleanup;
    private _t2=diag_tickTime;
    // Membership changes invalidate this order; avoid sorting every display frame.
    if (isNil "BRP_renderOrder") then {
        BRP_renderOrder=[];
        {if (!isNull _y) then {BRP_renderOrder pushBack [if (_y isKindOf "CAManBase") then {1} else {0},_x,_y];};} forEach BRP_actors;
        BRP_renderOrder sort true; BR102_due=-1;
    };
    call BR102_fnc_refreshRange;
    private _now=diag_tickTime;
    // Full-rate nearby, selected and telephoto subjects. Distant small infantry
    // update their skeletons in six staggered slots. Translation stays at render rate.
    private _detailDistance=((missionNamespace getVariable ["BRV45_detailDistance",100]) * (0.75/(BRP_fov max 0.06))) max 60 min 300;
    private _animMs=0; private _aimMs=0; private _moveMs=0; private _vehicleMs=0; private _poseCount=0; private _skipped=0;
    private _detailSq=_detailDistance*_detailDistance;
    {
        private _id = _x select 1;
        private _o = _x select 2;
        if (isNull _o) then {continue};
        private _man = (_x select 0)==1;
        private _updatePose=true; private _updateAim=true;
        if (_man && {_now<(_o getVariable ["BRV45_identityUntil",0])} && {_now>=(_o getVariable ["BRV45_identityDue",0])}) then {
            [_o] call BRV45_fnc_verifyIdentity;
            _o setVariable ["BRV45_identityDue",_now+0.25];
        };
        // Keep selected and very close subjects at render rate. Stagger other
        // skeletal corrections; native animation and translation remain active.
        if (_man && {BRP_playing} && {!BRP_loading} && {!(_x select 4)} && {(_o getVariable ["BRP_poseTime",-1])>=0}) then {
            private _closeSq=(_detailDistance*0.35)^2;
            private _d2=_x select 3;
            if (_d2>_detailSq) then {private _aimSlot=floor (_now*12+(_id mod 6)/6); _updateAim=_aimSlot!=(_o getVariable ["BRV46_aimSlot",-1]); if (_updateAim) then {_o setVariable ["BRV46_aimSlot",_aimSlot]};};
            private _hz=if (_d2<=_closeSq) then {0} else {if (_d2<=_detailSq) then {20} else {if (_d2<=4*_detailSq) then {12} else {8}}};
            private _signature=[_o getVariable ["BRP_animation",""],_o getVariable ["BRP_gesture",""],_o getVariable ["BRP_animationStart",-1],_o getVariable ["BRP_gestureStart",-1],_o getVariable ["BRP_dead",false],_o getVariable ["BRV42_down",false],objectParent _o,BRP_rate];
            private _slot=if (_hz==0) then {-1} else {floor (_now*_hz+(_id mod 12)/12)};
            _updatePose=_hz==0 || {_slot!=(_o getVariable ["BR102_detailSlot",-2])} || {!(_signature isEqualTo (_o getVariable ["BRV46_poseSignature",[]]))};
            if (_updatePose) then {_o setVariable ["BR102_detailSlot",_slot]; _o setVariable ["BRV46_poseSignature",_signature]};
        };
        if (_man && {!BRP_playing || {BRP_loading} || {_x select 4}}) then {_o setVariable ["BRV46_poseSignature",[]];};
        private _track = BRP_tracks getOrDefault [_id,[[],0]];
        private _samples = _track select 0;
        private _freeze=diag_frameNo>(_o getVariable ["DR365_warmUntil",-1]) && {!BRP_playing} && {!BRP_loading} && {(_o getVariable ["BRP_poseTime",-1])==BRP_time};
        if (_man) then {
            if (!_freeze && {!(_id in BRV41_proxies)} && {!(_o getVariable ["BRP_simActive",false])}) then {
                _o enableSimulation true; _o enableAI "ANIM"; _o setVariable ["BRP_simActive",true];
            };
        };
        if (!_freeze && {count _samples > 0} ) then {
            private _index = _track select 1;
            while {_index + 1 < count _samples && {((_samples select (_index+1)) select 1) <= BRP_time}} do {_index = _index+1;};
            _track set [1,_index];
            private _a = _samples select _index;
            private _b = _samples select ((_index+1) min (count _samples-1));
            private _gap = (_b select 1)-(_a select 1);
            private _f = if (_gap > 0 && {_gap <= 2000}) then {((BRP_time-(_a select 1))/_gap) max 0 min 1} else {0};
            private _falling=false;
            if (_man && {_id in BRV41_proxies}) then {
                private _entry=BRV41_proxies get _id;
                private _recorded=if (count _a>=12) then {_a select 11} else {[_a select 3] call BRP_fnc_worldPosition};
                private _base=_entry param [10,[]];
                if (count _base==0) then {_entry set [10,+_recorded]} else {
                    if (_recorded distance _base>2.5) then {[_id] call BRV41_fnc_removeFall; _o setVariable ["BRV41_fallStamp",BRP_time]; _o enableSimulation true; _o setVariable ["BRP_simActive",true];};
                };
            };
            private _timed=false;
            if (_man && {_id in DR365_falls || {_id in BRV41_proxies}}) then {
                // Native physics uses wall time. Prefer the replay clock for consistent seeks and slow motion.
                if (missionNamespace getVariable ["DR_nativeFalls",false] && {BRP_playing} && {BRP_rate==1}) then {
                    _falling=[_o,_id,_a,_b,_f] call DR365_fnc_fallPose;
                };
                if (!_falling) then {_timed=[_o,_id,_a,_b,_f] call DR_fnc_timedFall};
            };
            if (_falling) then {_o setVariable ["BRP_poseTime",BRP_time]; continue};
            if (_man && {!_timed} && {_updatePose}) then {
                private _pt=if (_profile) then {diag_tickTime} else {0};
                [_o,_a,_b,_f] call BRP_fnc_animate;
                if (_profile) then {_animMs=_animMs+diag_tickTime-_pt; _poseCount=_poseCount+1};
            };
            if (isNull objectParent _o) then {
            private _dir = (_a select 4) vectorAdd (((_b select 4) vectorDiff (_a select 4)) vectorMultiply _f);
            private _up = (_a select 5) vectorAdd (((_b select 5) vectorDiff (_a select 5)) vectorMultiply _f);
            if (vectorMagnitude _dir < 0.01) then {_dir=_a select 4;};
            _dir=vectorNormalized _dir;
            private _right=_dir vectorCrossProduct _up;
            if (vectorMagnitude _right > 0.01) then {_up=vectorNormalized (_right vectorCrossProduct _dir);};
            if (!(_man)) then {
                private _pt=if (_profile) then {diag_tickTime} else {0};
                private _curve=[];
                if (missionNamespace getVariable ["BRP_vehicleSmooth",true]) then {
                    _curve=[_o,_samples,_index,_f,_gap] call BRP_fnc_vehicleCurve;
                    _curve=[_o,_curve,_gap] call BRP_fnc_vehicleFilter;
                    _dir=_curve select 2; _up=_curve select 3;
                };
                _o setVariable ["BRP_vehiclePose",_curve];
                [_id,_o,_a,_b,_f] call BRP_fnc_vehicle;
                if (_profile) then {_vehicleMs=_vehicleMs+diag_tickTime-_pt};
            };
            // Only throttle identical stationary world transforms for distant infantry.
            // Refresh periodically to correct engine drift; always commit on seeks.
            private _stationary=_man && {BRP_playing} && {!BRP_loading} && {!(_x select 4)} && {(_x select 3)>(_detailDistance*0.35)^2} && {count _a>=12} && {count _b>=12} && {(_a select 11) isEqualTo (_b select 11)} && {(_a select 4) isEqualTo (_b select 4)} && {(_a select 5) isEqualTo (_b select 5)} && {vectorMagnitude (_a select 6)<0.01} && {vectorMagnitude (_b select 6)<0.01};
            private _key=if (_stationary) then {[_a select 11,_dir,_up]} else {[]};
            if (!_stationary || {!(_key isEqualTo (_o getVariable ["BRV45_transform",[]]))} || {_now>=(_o getVariable ["BRV45_transformDue",0])} || {(_o getVariable ["BRP_poseTime",-1])<0}) then {
                private _pt=if (_profile) then {diag_tickTime} else {0};
                [_o,_a,_b,_f,_gap,_dir,_up] call BRP_fnc_placeActor;
                _o setVariable ["BRV45_transform",_key];
                _o setVariable ["BRV45_transformDue",_now+0.15];
                if (_profile) then {_moveMs=_moveMs+diag_tickTime-_pt};
            } else {_skipped=_skipped+1};
            if (!(_man)) then {[_o] call BRP_fnc_vehicleDestruction;};
            if (_man && {!_falling} && {_updateAim} && {!(_o getVariable ["BRP_dead",false])}) then {
                private _eye=(_a select 7) vectorAdd (((_b select 7) vectorDiff (_a select 7)) vectorMultiply _f);
                private _wa=_a param [9,_a select 7]; private _wb=_b param [9,_b select 7];
                private _weapon=_wa vectorAdd ((_wb vectorDiff _wa) vectorMultiply _f);
                private _pt=if (_profile) then {diag_tickTime} else {0};
                [_o,_weapon,_eye] call BRP_fnc_aimPose;
                if (_profile) then {_aimMs=_aimMs+diag_tickTime-_pt};
            };
        } else {
            if (!_updatePose) then {continue};
            private _mount=objectParent _o;
            private _path=_mount unitTurret _o;
            if (!(_o getVariable ["BRP_dead",false]) && {count _path>0} && {_path select 0>=0} ) then {
                private _visual=[((BRP_context get _id) select 3) select 0] call BRP_fnc_payload;
                private _field=if (count _visual>27) then {9} else {7};
                private _left=_a param [_field,_a select 7];
                private _right=_b param [_field,_left];
                [_o,_mount,_left vectorAdd ((_right vectorDiff _left) vectorMultiply _f)] call BRP_fnc_turretPose;
            } else {[_o] call BRP_fnc_releaseTurretPose;};
        };
        };
        if (_freeze && {!_man} && {simulationEnabled _o}) then {_o enableSimulation false; _o setVelocity [0,0,0];};
        if (diag_frameNo>(_o getVariable ["DR365_warmUntil",-1]) && {!BRP_playing} && {!BRP_loading} && {_o getVariable ["BRP_simActive",false]}) then {
            _o setVelocity [0,0,0];
            if (_man) then {_o setAnimSpeedCoef 0; _o disableAI "ANIM";};
            _o enableSimulation false;
            _o setVariable ["BRP_simActive",false];
        };
        _o setVariable ["BRP_poseTime",BRP_time];
    } forEach BR102_near;
    if (_profile && {BRP_playing}) then {
        private _stats=missionNamespace getVariable ["BRV45_stats",[0,0,0,0,diag_tickTime,0,0,0,0,0,0]];
        { _stats set [_forEachIndex+5,(_stats select (_forEachIndex+5))+_x] } forEach [_animMs,_aimMs,_moveMs,_vehicleMs,_poseCount,_skipped];
        _stats set [0,(_stats select 0)+1];
        _stats set [1,(_stats select 1)+(_t1-_t0)];
        _stats set [2,(_stats select 2)+(_t2-_t1)];
        _stats set [3,(_stats select 3)+(diag_tickTime-_t2)];
        if (diag_tickTime-(_stats select 4)>=5) then {
            private _n=_stats select 0;
            diag_log format ["BRV44_PROFILE frames=%1 buildingMs=%2 ragdollMs=%3 actorsMs=%4 near=%5 proxies=%6 fps=%7",_n,1000*(_stats select 1)/_n,1000*(_stats select 2)/_n,1000*(_stats select 3)/_n,count BR102_near,count BRV41_proxies,diag_fps];
            diag_log format ["BRV45_DETAIL animationMs=%1 aimMs=%2 movementMs=%3 vehicleMs=%4 posesPerFrame=%5 skippedTransformsPerFrame=%6 detailM=%7",1000*(_stats select 5)/_n,1000*(_stats select 6)/_n,1000*(_stats select 7)/_n,1000*(_stats select 8)/_n,(_stats select 9)/_n,(_stats select 10)/_n,_detailDistance];
            _stats=[0,0,0,0,diag_tickTime,0,0,0,0,0,0];
        };
        missionNamespace setVariable ["BRV45_stats",_stats];
    };
};

