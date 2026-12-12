// Presentation-only date override. Recorded environment is always retained separately.
BRP_recordedDate=[]; BRP_lightDate=[]; BRP_lightOverride=false; BRP_nvg=false;
BR91_weatherOverride=[]; BR91_recordedWeather=[];
BRP_lightMessage="Recorded lighting"; BRP_lightCheck=0;
BRP_fnc_nvg={BRP_nvg=!BRP_nvg; camUseNVG BRP_nvg;};
BRP_fnc_restoreLight={
    if (count BRP_recordedDate!=5) exitWith {BRP_lightMessage="No recorded date available yet";};
    BRP_lightOverride=false; setDate BRP_recordedDate; BRP_date=+BRP_recordedDate;
    if (isMultiplayer && {!isServer} && {count BR91_recordedWeather==8}) then {BRP_environmentPending=+BR91_recordedWeather; [false] call BRP_fnc_applyEnvironment;};
    BRP_lightMessage="Recorded lighting restored";
    private _display=uiNamespace getVariable ["BRP_controls",displayNull];
    if (!isNull _display) then {
        BRP_syncLight=true;
        {(_display displayCtrl (910+_forEachIndex)) ctrlSetText str _x;} forEach BRP_recordedDate;
        (_display displayCtrl 915) sliderSetPosition ((BRP_recordedDate select 3)*60+(BRP_recordedDate select 4));
        BRP_syncLight=false;
    };
};
BRP_fnc_lightApply={
    params ["_d"];
    private _values=[]; private _valid=true;
    for "_i" from 0 to 4 do {
        private _text=ctrlText (_d displayCtrl (910+_i));
        if (_text=="" || {((toArray _text) findIf {_x<48 || {_x>57}})>=0}) then {_valid=false;};
        _values pushBack parseNumber _text;
    };
    _values params ["_year","_month","_day","_hour","_minute"];
    private _leap=_year mod 4==0 && {_year mod 100!=0 || {_year mod 400==0}};
    private _days=[31,if (_leap) then {29} else {28},31,30,31,30,31,31,30,31,30,31];
    if (_year<1900 || {_year>2100} || {_month<1 || {_month>12}} || {_day<1} || {_hour>23} || {_minute>59}) then {_valid=false;};
    if (_month>=1 && {_month<=12} && {_day>(_days select (_month-1))}) then {_valid=false;};
    // Arma's calendar omits Dec 31 in leap years; avoid silently selecting Jan 1.
    if (_leap && {_month==12} && {_day==31}) then {_valid=false;};
    if (!_valid) exitWith {BRP_lightMessage="Invalid date/time (Arma omits Dec 31 in leap years)";};
    BRP_lightDate=+_values; BRP_lightOverride=true; setDate BRP_lightDate;
    if (isMultiplayer && {!isServer} && {count BR91_recordedWeather==8}) then {BRP_environmentPending=+BR91_recordedWeather; [false] call BRP_fnc_applyEnvironment;};
    BRP_syncLight=true;
    (_d displayCtrl 915) sliderSetPosition (_hour*60+_minute);
    BRP_syncLight=false;
    BRP_lightMessage="Custom lighting only - recording unchanged";
};
BRP_fnc_lightFrame={
    if (BRP_lightOverride && {diag_tickTime>=BRP_lightCheck}) then {
        BRP_lightCheck=diag_tickTime+1;
        if (date isNotEqualTo BRP_lightDate) then {setDate BRP_lightDate;};
    };
};
BRP_fnc_lightUI={
    params ["_d"];
    private _x=safeZoneX+0.035*safeZoneW; private _y=safeZoneY+0.06*safeZoneH;
    private _bg=_d ctrlCreate ["RscText",900]; _bg ctrlSetPosition [_x,_y,0.38*safeZoneW,0.54*safeZoneH]; _bg ctrlSetBackgroundColor [0.018,0.026,0.032,0.96]; _bg ctrlCommit 0;
    private _title=_d ctrlCreate ["RscText",901]; _title ctrlSetText "LIGHTING AND WEATHER"; _title ctrlSetTextColor [0.55,0.86,0.82,1]; _title ctrlSetPosition [_x+0.01,_y,0.35*safeZoneW,0.035*safeZoneH]; _title ctrlCommit 0;
    private _date=if (BRP_lightOverride) then {BRP_lightDate} else {if (count BRP_recordedDate==5) then {BRP_recordedDate} else {date}};
    {
        private _label=_d ctrlCreate ["RscText",920+_forEachIndex]; _label ctrlSetText _x;
        private _left=safeZoneX+0.045*safeZoneW+_forEachIndex*0.071*safeZoneW;
        _label ctrlSetPosition [_left,_y+0.045*safeZoneH,0.068*safeZoneW,0.025*safeZoneH]; _label ctrlCommit 0;
        private _edit=_d ctrlCreate ["RscEdit",910+_forEachIndex]; _edit ctrlSetText str (_date select _forEachIndex);
        _edit ctrlSetPosition [_left,_y+0.075*safeZoneH,0.065*safeZoneW,0.032*safeZoneH]; _edit ctrlCommit 0;
    } forEach ["Year","Month","Day","Hour","Minute"];
    private _slider=_d ctrlCreate ["RscXSliderH",915];
    _slider ctrlSetPosition [safeZoneX+0.045*safeZoneW,_y+0.12*safeZoneH,0.35*safeZoneW,0.025*safeZoneH];
    _slider sliderSetRange [0,1439]; _slider sliderSetSpeed [1,60];
    _slider sliderSetPosition ((_date select 3)*60+(_date select 4)); _slider ctrlCommit 0;
    _slider ctrlSetTooltip "Time of day: midnight to 23:59. Drag to preview lighting.";
    _slider ctrlAddEventHandler ["SliderPosChanged",{
        if (missionNamespace getVariable ["BRP_syncLight",false]) exitWith {};
        private _d=ctrlParent (_this select 0); private _minutes=round (_this select 1);
        (_d displayCtrl 913) ctrlSetText str floor (_minutes/60); (_d displayCtrl 914) ctrlSetText str (_minutes mod 60);
        [_d] call BRP_fnc_lightApply;
    }];
    {
        _x params ["_text","_action"];
        private _b=_d ctrlCreate ["RscButton",930+_forEachIndex]; _b ctrlSetText _text;
        _b ctrlSetPosition [safeZoneX+0.045*safeZoneW+(_forEachIndex mod 2)*0.179*safeZoneW,_y+(0.165+0.045*floor (_forEachIndex/2))*safeZoneH,0.17*safeZoneW,0.035*safeZoneH];
        _b ctrlAddEventHandler ["ButtonClick",_action]; _b ctrlCommit 0;
    } forEach [
        ["Apply date / time",{[ctrlParent (_this select 0)] call BRP_fnc_lightApply;}],
        ["Recorded time (R)",{call BRP_fnc_restoreLight;}],
        ["Night vision (V)",{call BRP_fnc_nvg;}],
        ["Daylight preset",{private _d=ctrlParent (_this select 0); (_d displayCtrl 913) ctrlSetText "12"; (_d displayCtrl 914) ctrlSetText "0"; [_d] call BRP_fnc_lightApply;}]
    ];
    private _status=_d ctrlCreate ["RscStructuredText",940]; _status ctrlSetPosition [safeZoneX+0.045*safeZoneW,_y+0.265*safeZoneH,0.35*safeZoneW,0.08*safeZoneH]; _status ctrlCommit 0;
    private _values=if (count BR91_weatherOverride==3) then {BR91_weatherOverride} else {[overcast,rain,fog]};
    {
        private _i=_forEachIndex;
        private _row=_y+(0.34+0.041*_i)*safeZoneH;
        private _label=_d ctrlCreate ["RscText",941+_i];
        _label ctrlSetPosition [safeZoneX+0.045*safeZoneW,_row,0.13*safeZoneW,0.032*safeZoneH];
        _label ctrlSetText format ["%1  %2%3",_x,round (100*(_values select _i)),"%"]; _label ctrlCommit 0;
        private _bar=_d ctrlCreate ["RscXSliderH",944+_i];
        _bar ctrlSetPosition [safeZoneX+0.18*safeZoneW,_row,0.215*safeZoneW,0.032*safeZoneH];
        _bar sliderSetRange [0,100]; _bar sliderSetSpeed [1,10]; _bar sliderSetPosition (100*(_values select _i));
        _bar ctrlCommit 0;
        _bar ctrlAddEventHandler ["SliderPosChanged",{
            params ["_bar","_value"];
            private _i=(ctrlIDC _bar)-944;
            ((ctrlParent _bar) displayCtrl (941+_i)) ctrlSetText format ["%1  %2%3",["Cloud","Rain","Fog"] select _i,round _value,"%"];
        }];
    } forEach ["Cloud","Rain","Fog"];
    {
        private _b=_d ctrlCreate ["RscButton",947+_forEachIndex];
        _b ctrlSetText _x;
        _b ctrlSetPosition [safeZoneX+(0.045+0.179*_forEachIndex)*safeZoneW,_y+0.476*safeZoneH,0.17*safeZoneW,0.035*safeZoneH]; _b ctrlCommit 0;
        _b ctrlAddEventHandler ["ButtonClick",{
            params ["_button"]; private _d=ctrlParent _button;
            if (count BR91_recordedWeather!=8) exitWith {BRP_lightMessage="Waiting for recorded weather";};
            if (BRP_loading) exitWith {BRP_lightMessage="Wait for the checkpoint to load";};
            BR91_weatherOverride=if ((ctrlIDC _button)==947) then {[944,945,946] apply {(round (sliderPosition (_d displayCtrl _x)))/100}} else {[]};
            BRP_environmentPending=+BR91_recordedWeather;
            [true] call BRP_fnc_applyEnvironment;
            if (BR91_weatherOverride isEqualTo []) then {
                private _fog=BR91_recordedWeather select 3;
                if (_fog isEqualType []) then {_fog=_fog select 0;};
                {(_d displayCtrl (944+_forEachIndex)) sliderSetPosition _x;
                 (_d displayCtrl (941+_forEachIndex)) ctrlSetText format ["%1  %2%3",["Cloud","Rain","Fog"] select _forEachIndex,round _x,"%"];
                } forEach [(BR91_recordedWeather select 2)/10,(BR91_recordedWeather select 4)/10,100*_fog];
            };
        }];
    } forEach ["Apply weather","Restore recorded weather"];
    (_d displayCtrl 947) ctrlSetTooltip "Preview the cloud, rain and fog values set above.";
    (_d displayCtrl 948) ctrlSetTooltip "Follow the weather at the current replay time.";
    (_d displayCtrl 931) ctrlSetTooltip "Follow the time of day at the current replay time.";
    [_d] call BRP_fnc_compactLighting;
    [_d] call DRL_fnc_buildPanel;
};
BRP_fnc_lightUIFrame={
    params ["_d"];
    if (isNull (_d displayCtrl 932) || {!ctrlShown (_d displayCtrl 932)}) exitWith {};
    (_d displayCtrl 932) ctrlSetText (if (BRP_nvg) then {"Night vision: ON (V)"} else {"Night vision: OFF (V)"});
    private _ready=count BR91_recordedWeather==8 && {!BRP_loading} && {BRP_seekTarget<0};
    {(_d displayCtrl _x) ctrlEnable _ready} forEach [947,948];
    (_d displayCtrl 931) ctrlEnable (count BRP_recordedDate==5);
    private _time=if (count BRP_recordedDate==5) then {
        private _digits=BRP_recordedDate apply {if (_x<10) then {"0"+str _x} else {str _x}};
        format ["%1-%2-%3  %4:%5",_digits select 0,_digits select 1,_digits select 2,_digits select 3,_digits select 4]
    } else {"Waiting for recording"};
    (_d displayCtrl 940) ctrlSetStructuredText parseText format ["<t size='0.8'>%1   |   Recorded: %2<br/>WEATHER   /   %3</t>",BRP_lightMessage,_time,if (count BR91_weatherOverride==3) then {"Custom"} else {"Recorded"}];
};
