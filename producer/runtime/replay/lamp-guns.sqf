private _mounts=[];
private _registered=[];
// A gun light needs a real bore: both gun memory points must exist on the hull.
// Airframes without one are handled by the fixed-emitter files instead.
BR89_fnc_gunMount={
 params ["_heli"];
 private _names=(_heli selectionNames "Memory") apply {toLower _x};
 (allTurrets [_heli,false]) findIf {
  private _cfg=[_heli,_x] call BIS_fnc_turretConfig;
  private _beg=toLower (getText (_cfg >> "gunBeg"));
  private _end=toLower (getText (_cfg >> "gunEnd"));
  _beg!="" && {_end!=""} && {_beg in _names} && {_end in _names} && {getNumber (_cfg >> "isPersonTurret")==0}
 }>=0
};
while {BRP_running} do {
 {
 private _heli=_x;
 _registered pushBack _heli;
 {
  private _path=_x;
  private _cfg=[_heli,_path] call BIS_fnc_turretConfig;
  private _beg=getText (_cfg >> "gunBeg");
  private _end=getText (_cfg >> "gunEnd");
  private _names=(_heli selectionNames "Memory") apply {toLower _x};
  if (_beg!="" && {_end!=""} && {toLower _beg in _names} && {toLower _end in _names} && {getNumber (_cfg >> "isPersonTurret")==0}) then {
   private _key=format ["C2_gunLight_%1",_path];
   _mounts pushBack [_heli,_path,_beg,_end,_key,objNull];
  };
 } forEach (allTurrets [_heli,false]);
} forEach (BR89_helis select {alive _x && {!(_x in _registered)} && {[_x] call BR89_fnc_gunMount}});
 _registered=_registered select {alive _x};
 private _eye=positionCameraToWorld [0,0,0];
 {
  _x params ["_heli","_path","_beg","_end","_key","_light"];
  private _near=!isNull _heli && {!isObjectHidden _heli} && {alive _heli} && {_eye distance _heli<1200};
  if (!_near && {!isNull _light}) then {deleteVehicle _light;_light=objNull;_x set [5,objNull];};
  if (_near && {isNull _light}) then {
   private _muzzle=_heli selectionPosition [_beg,"Memory"];
   private _rear=_heli selectionPosition [_end,"Memory"];
   private _barrel=vectorNormalized (_muzzle vectorDiff _rear);
   private _basis=_heli selectionVectorDirAndUp [_beg,"Memory"];
   private _forward=vectorNormalized (_basis select 0);
   private _up=vectorNormalized (_basis select 1);
   private _right=vectorNormalized (_forward vectorCrossProduct _up);
   if (vectorMagnitude _barrel>0.9 && {vectorMagnitude _right>0.9}) then {
    // Express the barrel in the animated memory point's coordinate frame.
    private _dir=[_barrel vectorDotProduct _right,_barrel vectorDotProduct _forward,_barrel vectorDotProduct _up];
    private _side=vectorNormalized (_dir vectorCrossProduct [0,0,1]);
    if (vectorMagnitude _side<0.1) then {_side=[1,0,0];};
    private _lightUp=vectorNormalized (_side vectorCrossProduct _dir);
    _light="#lightreflector" createVehicleLocal [0,0,0];
    _light setLightIntensity 0;
    _light attachTo [_heli,[0,0,0],_beg,true];
    _light setVectorDirAndUp [_dir,_lightUp];
    _light setLightAmbient [0,0,0];
    _light setLightConePars [69,51.75,2];
    _light setLightAttenuation [0,0,0,0.01,187.5,200];
    _light setLightUseFlare true;
    _light setLightFlareSize 1.26;
    _light setLightFlareMaxDistance 1000;
    _light setLightDayLight true;
    _x set [5,_light];
   };
  };
  if (!isNull _light) then {
   private _on=_path in (_heli getVariable ["BR89_lit",[]]);
   _light setLightColor [1,0,0];
   _light setLightIntensity (if (_on) then {7500} else {0});
  };
 } forEach _mounts;
 _mounts=_mounts select {alive (_x select 0)};
 uiSleep 0.2;
};
