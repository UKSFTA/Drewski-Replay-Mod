// A dedicated server has no interface, so it takes the headless path: the same
// playback machinery, driven by a scheduler instead of a render loop. A client
// keeps the viewer bootstrap and its behaviour is unchanged.
BRP_headless = missionNamespace getVariable ["BRP_headless",isDedicated];
if (!hasInterface) exitWith {
    if (BRP_headless) then {[] spawn (compile preprocessFileLineNumbers "replay\headless.sqf");};
};
enableSaving [false,false];
[] spawn (compile preprocessFileLineNumbers "replay\bootstrap.sqf");
