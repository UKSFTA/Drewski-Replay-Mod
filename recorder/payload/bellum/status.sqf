// Startup receipt only. Recording problems are logged, never announced in match.
// Non-modal startup receipt. No description.ext classes, dialog, input capture or respawn hooks.
if (!hasInterface || {BAR_statusSeconds<=0}) exitWith {};
disableSerialization;
waitUntil {sleep 0.1; !isNull findDisplay 46};
private _display=findDisplay 46;
private _control=_display ctrlCreate ["RscStructuredText",-1];
_control ctrlSetPosition [safeZoneX+0.018*safeZoneW,safeZoneY+0.045*safeZoneH,0.29*safeZoneW,0.095*safeZoneH];
_control ctrlSetBackgroundColor [0.015,0.025,0.03,0.88]; _control ctrlCommit 0;
private _until=diag_tickTime+BAR_statusSeconds;
while {diag_tickTime<_until && {!isNull _control}} do {
    private _status=missionNamespace getVariable ["BAR_status",[]];
    private _title="Drewski Replay Mod"; private _body="Waiting for server logging confirmation..."; private _color="#e4c786";
    if (count _status==5) then {
        _status params ["_packets","_bytes","_dropped","_stamp","_running"];
        private _fresh=abs (serverTime-_stamp)<6;
        if (_running && {_fresh} && {_packets>0}) then {_title="Recording enabled"; _color="#91dcc0";};
        if (!_running) then {_title="Recording ended";};

        _body=format ["%1 log packets | payload ~%2 KB | %3 dropped<br/>Excludes RPT timestamps/other mods",_packets,(_bytes/1024) toFixed 1,_dropped];

    };
    _control ctrlSetStructuredText parseText format ["<t size='0.9' color='%1'>%2</t><br/><t size='0.7'>%3</t>",_color,_title,_body];
    sleep 0.5;
};
ctrlDelete _control;
