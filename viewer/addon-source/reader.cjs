'use strict';
const fs = require('node:fs'), path = require('node:path');
const {member, savePbo, names} = require('../../producer/portable/lib/pbo-runtime.cjs');
const masks = {
  Upper:['spine','spine1','neck','neck1','head'],
  Stance:['spine','spine1','neck','neck1','head','pelvis','leftupleg','leftleg','leftfoot','lefttoebase','rightupleg','rightleg','rightfoot','righttoebase','spine2','spine3','leftshoulder','rightshoulder','leftarm','rightarm','leftforearm','rightforearm','lefthand','righthand','weapon']
};
masks.Full='pelvis spine spine1 spine2 spine3 camera weapon launcher neck neck1 head face_hub leftshoulder leftarm leftarmroll leftforearm leftforearmroll lefthand lefthandring lefthandring1 lefthandring2 lefthandring3 lefthandpinky1 lefthandpinky2 lefthandpinky3 lefthandmiddle1 lefthandmiddle2 lefthandmiddle3 lefthandindex1 lefthandindex2 lefthandindex3 lefthandthumb1 lefthandthumb2 lefthandthumb3 rightshoulder rightarm rightarmroll rightforearm rightforearmroll righthand righthandring righthandring1 righthandring2 righthandring3 righthandpinky1 righthandpinky2 righthandpinky3 righthandmiddle1 righthandmiddle2 righthandmiddle3 righthandindex1 righthandindex2 righthandindex3 righthandthumb1 righthandthumb2 righthandthumb3 leftupleg leftuplegroll leftleg leftlegroll leftfoot lefttoebase rightupleg rightuplegroll rightleg rightlegroll rightfoot righttoebase'.split(' ');

const {limits,mounts,xml,key,storage,className,keyName} = require('../../producer/portable/lib/registry.cjs');
const native = require('../../producer/bake/lib/motion-config.json');
const flags='aiming="";aimingBody="";head="";weaponIK=0;leftHandIKBeg=0;leftHandIKEnd=0;leftHandIKCurve[]={0};rightHandIKBeg=0;rightHandIKEnd=0;rightHandIKCurve[]={0};variantsPlayer[]={};variantsAI[]={};connectTo[]={};interpolateTo[]={};interpolateWith[]={};';
function assets() {
  const states=[], defaults=[], defaultPath=native.amovpercmstpsraswrfldnon.file;
  for(const [mask,count] of Object.entries(limits))for(let i=0;i<count;i++){
    const slot=storage(mask,i);
    for(const [mode] of mounts){
      const name=keyName(slot,mode);
      states.push('class '+className(slot,mode)+':DRTemplate{file="$'+name+'";mask="DR'+mask+'";};');
      defaults.push(key(name,defaultPath));
    }
  }
  const leases=Array.from({length:128},(_,i)=>'R'+i);
  const blends=Object.entries(masks).map(([k,v])=>'DR'+k+'[]={'+v.map(n=>'"'+n+'",1').join(',')+'};').join('');
  const declarations=names.map(n=>'class '+n+';').join('');
  const aliases=names.map((n,i)=>'class DRNative'+i+':'+n+'{'+flags+'};').join('\n');
  const config='class CfgPatches{class DRPortableDirect{units[]={};weapons[]={};requiredAddons[]={"A3_Characters_F_BLUFOR","A3_Anims_F_Config_Sdr"};};};\n'+
    'class CfgMovesBasic;class CfgMovesMaleSdr:CfgMovesBasic{class BlendAnims{'+blends+'};class States{'+declarations+aliases+
    'class DRTemplate:AmovPknlMstpSrasWrflDnon{looped=0;static=1;preload=0;speed=-10000;'+flags+'};'+states.join('\n')+'};};\n'+
    leases.map(l=>'class DRMoves'+l+':CfgMovesMaleSdr{};').join('')+'\nclass CfgVehicles{class B_Soldier_F;'+
    leases.map(l=>'class DRCarrier'+l+':B_Soldier_F{scope=1;moves="DRMoves'+l+'";};').join('')+'};';
  return [['config.cpp',Buffer.from(config)],['stringtable.xml',Buffer.from(xml(defaults))]];
}
function build(root) {
  const addons=path.join(root,'addons');
  fs.mkdirSync(addons,{recursive:true});
  savePbo(path.join(addons,'dr_portable.pbo'),assets().map(([name,data])=>member(name,data)),'dr_portable');
}
module.exports = { build, assets };
