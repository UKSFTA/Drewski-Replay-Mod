BRP_fnc_toggleLighting={params ["_d"]; [_d,["lighting", "players"] select ((_d getVariable ["BRP_panel",""])=="lighting")] call BRP_fnc_panel;
};
BRP_fnc_compactLighting={
    params ["_d"];
    private _old=[safeZoneX+1.4*BRP_gridW,safeZoneY+1.5*BRP_gridH];
    {private _c=_d displayCtrl _x; private _p=ctrlPosition _c;
        _c ctrlSetPosition [safeZoneX+1.0*BRP_gridW+((_p select 0)-(_old select 0)),safeZoneY+2.25*BRP_gridH+((_p select 1)-(_old select 1)),(_p select 2),(_p select 3)];
        // The lighting panel lays out its own rows in lighting.sqf at 0.4 grid
        // units, so its font stays on that tier here. Raising it alone would
        // overlap rows this file does not place.
        _c ctrlSetFontHeight (0.4*BRP_gridH); _c ctrlCommit 0;
    } forEach [900,901,910,911,912,913,914,915,920,921,922,923,924,930,931,932,933,940,941,942,943,944,945,946,947,948];
};
BRP_fnc_uiHit={
    params ["_d","_mx","_my"]; private _hit=false;
    {private _c=_d displayCtrl _x; if (!isNull _c && {ctrlShown _c}) then {private _p=ctrlPosition _c; if (_mx>=(_p select 0) && {_mx<=(_p select 0)+(_p select 2)} && {_my>=(_p select 1)} && {_my<=(_p select 1)+(_p select 3)}) exitWith {_hit=true;};};} forEach [100,800,850,900,1000,1050,1100,1200,1300];
    _hit
};
// The band, in grid units: the background, then each row's offset from the top
// of the band and its height. The band is 4.9 units of the safe zone's 25, so
// it holds its proportion at every interface size and its last row (24.65 of
// 25) stays inside the safe zone. Buttons share the row that the hint row of
// the clean view uses; the two never appear together.
BRP_fnc_compactTimeline={
    params ["_d","_interactive"];
    private _g=BRP_gridH; private _gw=BRP_gridW;
    {
        _x params ["_id","_cx","_cy","_w","_h","_font"];
        private _c=_d displayCtrl _id;
        if (!isNull _c) then {
            _c ctrlSetPosition [safeZoneX+_cx*_gw,safeZoneY+_cy*_g,_w*_gw,_h*_g];
            _c ctrlSetFontHeight (_font*_g); _c ctrlCommit 0;
        };
    } forEach [
        [100,1.0,19.75,38.0,4.9,0.46],
        [101,1.48,19.95,37.0,0.95,0.58],
        [102,1.48,20.95,37.0,0.85,0.46],
        [105,1.48,21.85,37.0,0.85,0.46],
        [104,1.48,22.75,37.0,0.9,0.46],
        [103,1.48,23.7,37.0,0.95,0.46],
        [121,14.4,10.5,11.2,2.25,0.55]
    ];
    (_d displayCtrl 100) ctrlSetBackgroundColor [0.018,0.027,0.033,0.92];
    if (_interactive) then {
        { _x params ["_id","_cx","_w"];
            private _c=_d displayCtrl _id;
            if (!isNull _c) then {
                _c ctrlSetPosition [safeZoneX+_cx*_gw,safeZoneY+22.75*_g,_w*_gw,0.9*_g];
                _c ctrlSetFontHeight (BRP_fontBody*_g); _c ctrlCommit 0;
            };
        } forEach [[117,29.0,9.6],[110,1.5,6.2],[111,8.0,5.0],[112,13.4,1.5],[113,15.3,1.5],[114,17.2,2.4],[115,20.0,3.4],[116,23.8,4.6]];
        (_d displayCtrl 112) ctrlSetTooltip "Zoom timeline in (also mouse wheel over the timeline)";
        (_d displayCtrl 113) ctrlSetTooltip "Zoom timeline out";
        (_d displayCtrl 114) ctrlSetTooltip "Fit the complete replay duration";
    };
};
