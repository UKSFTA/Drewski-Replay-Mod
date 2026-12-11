if (!isServer) exitWith {};
[] spawn {
    waitUntil {sleep 0.2; !isNil "BAR_fnc_finishSession"};
    private _medical = !isNil "ace_medical_fnc_setUnconscious";
    private _custom = isClass (configFile >> "CfgVehicles" >> "DRQA_Offroad");
    private _group = createGroup [west,true];
    private _unitType = if (_custom) then {"DRQA_Soldier"} else {"B_Soldier_F"};
    private _carType = if (_custom) then {"DRQA_Offroad"} else {"C_Offroad_01_F"};
    if (isClass (configFile >> "CfgVehicles" >> "rhsusf_army_ocp_rifleman")) then { _unitType="rhsusf_army_ocp_rifleman"; };
    if (isClass (configFile >> "CfgVehicles" >> "rhsusf_m1025_w")) then { _carType="rhsusf_m1025_w"; };
    private _unit = _group createUnit [_unitType,[120,125,0],[],0,"NONE"];
    private _car = createVehicle [_carType,[130,125,0],[],0,"NONE"];
    private _longVehicles = [];
    if (_custom) then {
        private _types = "configName _x find 'DRQA_Vehicle_Replay_' == 0" configClasses (configFile >> "CfgVehicles");
        {
            _longVehicles pushBack (createVehicle [configName _x,[140 + 12*_forEachIndex,120,0],[],0,"NONE"]);
        } forEach _types;
        waitUntil {sleep 0.2; _longVehicles findIf {(_x getVariable ["BAR_id",-1])<0}<0};
        {
            diag_log format ["DRQA_LONG|%1|%2|%3",_x getVariable "BAR_id",typeOf _x,getText (configFile >> "CfgVehicles" >> typeOf _x >> "displayName")];
        } forEach _longVehicles;
    };
    if (isClass (configFile >> "CfgVehicles" >> "TFAR_rt1523g")) then {
        removeBackpack _unit;
        _unit addBackpack "TFAR_rt1523g";
        diag_log format ["DRQA_RADIO|%1",backpack _unit];
    };
    if (_medical) then { _unit addItem "ACE_fieldDressing"; };
    _unit setUnitPos "MIDDLE";
    _unit doMove [125,130,0];
    waitUntil { sleep 0.2; (_unit getVariable ["BAR_id",-1])>=0 && {(_car getVariable ["BAR_id",-1])>=0} };
    private _id = _unit getVariable "BAR_id";
    private _carId = _car getVariable "BAR_id";
    // Writer boundary fixture. Inject an already captured row to isolate disk transport.
    private _field=toArray "DRQA_";
    _field resize 118;
    for "_n" from 5 to 117 do {_field set [_n,65];};
    private _name=toString _field;
    private _identity=toArray ([_name,_name,_name,_name,"1"] joinString "|");
    private _shot=["s",call BAR_fnc_ms,_id,812345,12000,12500,150,0,100,0,-1];
    for "_n" from 0 to (count _identity-1) step 2 do {
        _shot pushBack ((_identity select _n)*128 + (_identity param [_n+1,0]));
    };
    _shot call BAR_fnc_emit;
    diag_log format ["DRQA_LONG_SHOT|%1",count _identity];
    diag_log format ["DRQA_ACTORS|%1|%2|%3|%4|%5",_medical,_id,typeOf _unit,_carId,typeOf _car];
    if (isClass (configFile >> "CfgPatches" >> "ace_gestures")) then {
        private _actions=configFile >> "CfgMovesBasic" >> "ManActions";
        private _action="ace_gestures_forward";
        if (isText (_actions >> _action)) then {
            _unit playActionNow _action;
            sleep 0.22;
            diag_log format ["DRQA_GESTURE|%1|%2",_action,gestureState _unit];
        };
    };
    sleep 3;
    if (_medical) then { [_unit,true,3] call ace_medical_fnc_setUnconscious; } else { _unit setUnconscious true; };
    sleep 2;
    diag_log format ["DRQA_DOWN|%1|%2|%3",lifeState _unit,_unit getVariable ["ACE_isUnconscious",false],animationState _unit];
    if (_medical) then { [_unit,false] call ace_medical_fnc_setUnconscious; } else { _unit setUnconscious false; };
    sleep 4;
    diag_log format ["DRQA_UP|%1|%2|%3",lifeState _unit,_unit getVariable ["ACE_isUnconscious",false],animationState _unit];
    // Engine captive flag. It feeds the replay's [RESTRAINED] label, so record both states.
    _unit setCaptive true;
    sleep 1.5;
    diag_log format ["DRQA_CAPTIVE|on|%1",captive _unit];
    _unit setCaptive false;
    sleep 1.5;
    diag_log format ["DRQA_CAPTIVE|off|%1",captive _unit];
    _unit moveInDriver _car;
    _car engineOn true;
    sleep 3;
    diag_log format ["DRQA_SEAT|%1|%2",!isNull objectParent _unit,isEngineOn _car];
    if (count _longVehicles > 0) then { sleep 5; };
    call BAR_fnc_finishSession;
    diag_log "DRQA_DONE";
};
