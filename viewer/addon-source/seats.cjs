'use strict';
const fs=require('node:fs'),path=require('node:path'),assert=require('node:assert/strict');
const lib=path.resolve(__dirname,'../../producer/bake/lib');
const C=require(path.join(lib,'pose-codec.cjs')),F=require(path.join(lib,'formats.cjs'));
const {member,savePbo}=require('../../producer/portable/lib/pbo-runtime.cjs');
// The game ships the folder as Addons; older Linux extracts use addons.
function gamePbo(game) {
for(const dir of ['Heli/Addons','Heli/addons']){const file=path.join(game,dir,'cargoposes_f_heli.pbo');if(fs.existsSync(file))return file;}
throw new Error('Choose the Arma 3 installation that contains Heli/Addons/cargoposes_f_heli.pbo.');
}
// entries is the addon file list, sorted so the legacy PBO and the HEMTT
// addon folder carry the same order.
function assets(game) {
const {files}=F.pbo(gamePbo(game));
const parents=require(path.join(lib,'skeleton.json')),fit=require(path.join(lib,'bind-pivots.json'));
const joints=['spine','spine1'],ids=joints.map(j=>C.names.indexOf(j));
const states=[],entries=[],numbers=[];
const degrees=Math.PI/180;
function product([x,y,z,w],[a,b,c,d]){return [w*a+x*d+y*c-z*b,w*b-x*c+y*d+z*a,w*c+x*b-y*a+z*d,w*d-x*a-y*b-z*c];}
function rotate(frame,bone,q){
 const j=C.names.indexOf(bone),parent=C.names.indexOf(parents[bone]),p=C.absolutePose(frame)(parent)[0],k=j*7;
 const old=Array.from(frame.slice(k,k+4)),after=product(product(product(C.inv(p),q),p),old);
 const pivot=fit[bone].centre,a=C.rot(old,pivot),b=C.rot(after,pivot);
 frame.set(after,k);for(let i=0;i<3;i++)frame[k+4+i]+=a[i]-b[i];
}
function axis(x,y,z,angle){const s=Math.sin(angle/2);return [x*s,y*s,z*s,Math.cos(angle/2)];}
for(const [name,bytes] of files){
 const match=/^anim\/(passenger_(?:inside|flatground|bench)_\d+)aim\.rtm$/i.exec(name);if(!match)continue;
 const original=C.decode(bytes),base=C.sample(original,0.5),clip=match[1]+'_aim';
 const bones=F.bmtr(bytes).bones.map(x=>x.toLowerCase());assert(joints.every(x=>bones.includes(x)));
 const ix=numbers.length;numbers.push(clip);
 
 // Separate two-degree elevation rows prevent engine phase interpolation across different yaw sweeps.
 for(let el=-70;el<=70;el+=2){const frames=[];
  for(let yaw=-120;yaw<=120;yaw+=8){
   const frame=base.slice();
   for(const [bone,w] of [['spine',.3],['spine1',.7]]){
    const y=axis(0,0,1,-yaw*degrees*w);
    rotate(frame,bone,y);
   }
   const right= yaw*degrees;
   for(const [bone,w] of [['spine',.3],['spine1',.7]])rotate(frame,bone,axis(-Math.cos(right),Math.sin(right),0,el*degrees*w));
   const packed=F.bmtr(C.encode([frame],[0])).frames[0];frames.push(Buffer.concat(ids.map(i=>packed.subarray(14*i,14*i+14))));
  }
 const n=frames.length;const times=Buffer.alloc(n*4);for(let i=0;i<n;i++)times.writeFloatLE(i/(n-1),i*4);
 const label=ix+'P'+((el+70)/2);const file='p'+label+'.rtm';entries.push([file,F.writeBmtr({flag:0,motion:Buffer.alloc(12),unused:0,bones:joints,props:[],phases:times,frames})]);
 states.push('class DR364Pose'+label+':AmovPknlMstpSrasWrflDnon {file="\\dr364seats\\'+file+'";mask="DR364Spine";speed=-1;looped=0;static=1;aiming="";aimingBody="";head="";weaponIK=0;};');
}
}
assert(numbers.includes('passenger_flatground_2_aim')&&numbers.includes('passenger_inside_2_aim'));
entries.push(['config.cpp',Buffer.from('class CfgPatches{class DR364Seats{requiredVersion=2.18;requiredAddons[]={"A3_Anims_F_Config_Sdr"};units[]={};weapons[]={};};};class CfgMovesBasic;class CfgMovesMaleSdr:CfgMovesBasic{class BlendAnims{DR364Spine[]={"spine",1,"spine1",1};};class States{class AmovPknlMstpSrasWrflDnon;'+states.join('\n')+'};};')]);
const runtime=fs.readFileSync(path.join(__dirname,'../../producer/runtime/replay/animation.sqf'),'utf8');
assert(runtime.includes(JSON.stringify(numbers)),'Seat index and viewer runtime differ');
return entries.sort(([a],[b])=>a.localeCompare(b,'en'));
}
function build(game,destination){savePbo(path.join(destination,'addons','dr364seats.pbo'),assets(game).map(([name,data])=>member(name,data,false)),'dr364seats');}
module.exports={build,assets};
