BR89_floods=[];
addMissionEventHandler ["Draw3D",{
 {
  _x params ["_heli","_lights"];
  if (isNull _heli) then {continue};
  private _origin=_heli modelToWorldWorld [0,0,0];
  {
   _x params ["_light","_mount","_dir","_up"];
   if (isNull _light) then {continue};
   private _pos=_heli modelToWorldVisualWorld _mount;
   _light attachTo [_heli,_heli vectorWorldToModel (_pos vectorDiff _origin)];
   _light setVectorDirAndUp [
    _heli vectorWorldToModel (_heli vectorModelToWorldVisual _dir),
    _heli vectorWorldToModel (_heli vectorModelToWorldVisual _up)
   ];
  } forEach _lights;
 } forEach BR89_floods;
}];
while {BRP_running} do {
 private _eye=positionCameraToWorld [0,0,0];
 // Off removes the emitter, including its flare. Recreate only when power and pilot rules allow it.
 private _wanted=BR89_helis select {!isNull _x && {!isObjectHidden _x} && {alive _x} && {_eye distance _x<1200} && {_x getVariable ["C2_searchlightOn",true]}};
 {
  _x params ["_heli","_light"];
  if !(_heli in _wanted) then {{deleteVehicle (_x select 0)} forEach _light;};
 } forEach BR89_floods;
 BR89_floods=BR89_floods select {(_x select 0) in _wanted};
 {
  private _heli=_x;
  if (BR89_floods findIf {(_x select 0)==_heli}<0) then {
   // Locate the forward hull surface, avoiding rotor-tip bounding-box estimates.
   private _nose=_heli getVariable ["C2_searchlightOffset",[]];
   if (_nose isEqualTo []) then {
    _nose=[0,4.8,-0.4];
    private _start=_heli modelToWorldWorld [0,20,-0.4];
    private _end=_heli modelToWorldWorld [0,0,-0.4];
    {
     private _hits=lineIntersectsSurfaces [_start,_end,objNull,objNull,true,-1,_x,"NONE"];
     private _index=_hits findIf {(_x select 2)==_heli || {(_x select 3)==_heli}};
     if (_index>=0) exitWith {
      _nose=(_heli worldToModel (ASLToAGL ((_hits select _index) select 0))) vectorAdd [0,0.15,-0.05];
     };
    } forEach ["FIRE","GEOM"];
    _heli setVariable ["C2_searchlightOffset",_nose];
   };
   // Twin-emitter airframes declare a second position light, or a Reflectors
   // config with more than one entry. Everything else uses the nose emitter.
   private _reflectors=configOf _heli >> "Reflectors";
   private _twin=(isClass _reflectors && {count ("true" configClasses _reflectors)>1}) || {"positionlight_green_1_pos" in ((_heli selectionNames "Memory") apply {toLower _x})};
   private _trim=if (_twin) then {[0,0.35,-0.3]} else {[0,2,-1.5]};
   private _emitters=[[_nose vectorAdd _trim,[0,cos 5,-sin 5],[0,sin 5,cos 5]]];
   if (_twin) then {
    {
     _x params ["_point","_side"];
     private _mount=_heli selectionPosition [_point,"Memory"];
     if (_mount isEqualTo [0,0,0]) then {_mount=[3.4*_side,-3.23,-1.75];};
     _emitters pushBack [_mount vectorAdd [0.12*_side,0,0],[_side*cos 5,0,-sin 5],[_side*sin 5,0,cos 5]];
    } forEach [["positionlight_red_1_pos",-1],["positionlight_green_1_pos",1]];
   };
   private _lights=[];
   {
    _x params ["_mount","_dir","_up"];
    private _light="#lightreflector" createVehicleLocal [0,0,0];
    _light setLightIntensity 0;
    _light attachTo [_heli,_mount];
    _light setVectorDirAndUp [_dir,_up];
   _light setLightColor [1,0,0];
   _light setLightAmbient [0,0,0];
   _light setLightConePars [82.8,62.1,2];
   _light setLightAttenuation [0,0,0,0.005102041,472.5,504];
   _light setLightUseFlare true;
   _light setLightFlareSize 1.26;
   _light setLightFlareMaxDistance 1000;
   _light setLightDayLight true;
   _light setLightIntensity 7500;
    _lights pushBack [_light,_mount,_dir,_up];
   } forEach _emitters;
   BR89_floods pushBack [_heli,_lights];
  };
 } forEach _wanted;
 uiSleep 0.2;
};
