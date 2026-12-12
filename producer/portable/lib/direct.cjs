'use strict';
const fs=require('node:fs'),path=require('node:path'),assert=require('node:assert/strict');
const {randomUUID}=require('node:crypto');
const {openPbo,unpack,member,savePbo,sha,leaseInit,names,expandPage}=require('./pbo-runtime.cjs');
const {loadBanks,discover,replaceOnce,rewriteAddons,page,text,digest,legacyAddons}=require('./sources.cjs');
const {limits,mounts,xml,key,storage,className,keyName,fileName}=require('./registry.cjs');
const {compactEntries}=require('./compact-entries.cjs');
const {verify}=require('./verify-output.cjs');
const {decodeMoves}=require('./move-pages.cjs');
const {decodeNativePage}=require('./native-carrier.cjs');
const cap=300*1024*1024;
const nativeNames=new Map(names.map((name,i)=>[name.toLowerCase(),i]));
const pageData=n=>/^replay\\(?:chunks|state-blocks)\\/.test(n);
const fileBudget=entries=>entries.reduce((sum,e)=>sum+21+Buffer.byteLength(e.name)+e.body.length,42);

function bindAssets(sources) {
  const curves=new Map(),files=new Map(),slots=new Map(),classes=new Map();
  const counts={Upper:0,Stance:0,Full:0};
  for(const {id,mask,bytes} of sources){
    assert(!curves.has(id),'Duplicate native curve '+id);
    const hash=sha(bytes),file=fileName(hash),pair=mask+':'+hash;
    if(files.has(file)){
      assert(bytes.equals(files.get(file)),'Native file digest collision '+file);
    }else files.set(file,bytes);
    if(!slots.has(pair)){
      const slot=storage(mask,counts[mask]++);
      slots.set(pair,slot);
      classes.set(slot,{mask,file,hash});
    }
    curves.set(id,slots.get(pair));
  }
  return {curves,files,classes,counts};
}

function runtime(name,source,id,legacy) {
  if(name==='mission.sqm')return rewriteAddons(source,legacy);
  if(name==='init.sqf')return leaseInit(id)+source;
  if(name==='replay\\pitch.sqf'){
    return replaceOnce(source,legacy?/private _required = \["BR116Layer","BR117Core"\];\s*for "_bank".*?; \};/:/private _required = \["BR116Layer","BR117Core"\];\s*_required pushBack "dr365b\d+";/i,'private _required=["DRPortableDirect"];');
  }
  if(name==='replay\\actors.sqf'){
    const spawned=replaceOnce(source,'createUnit [_class,ASLToAGL _pos','createUnit [DR_carrierClass,ASLToAGL _pos');
    return replaceOnce(spawned,'_o disableAI "ALL"; _o enableAI "ANIM";','_o setVariable ["DR_recordedClass",_class]; _o disableAI "ALL"; _o enableAI "ANIM";');
  }
  assert.equal(name,'replay\\layer116.sqf');
  if(legacy)source=replaceOnce(source,'parseSimpleArray loadFile format ["\\br117core\\pages\\%1.sqf",_g]','parseSimpleArray ([format ["moves\\%1.sqf",_g]] call BR116_fnc_readPage)');
  // Change the class name only. Arma receives the original normalized clock, blend and reset flags.
  return replaceOnce(source,'_actor switchGesture [_name,','_actor switchGesture [_name+(if(isMultiplayer)then{"_M"}else{""}),');
}

function rewrite(source,banks,id,world) {
  const binding=bindAssets(banks.items),scheduled=new Set(),expectedPages=new Map(),added=[];
  const required=new Set(['mission.sqm','init.sqf','replay\\pitch.sqf','replay\\actors.sqf','replay\\layer116.sqf']);
  function transform(name,rows){
    for(const [, [moves,gestures]] of rows){
      for(const move of moves){
        const native=nativeNames.get(move[6].toLowerCase());
        assert(native!==undefined,'Unrecognized animation '+move[6]);
        if(!banks.specialId){
          const match=/^DR365B\d+N(\d+)$/i.exec(move[2]);
          assert(match && native===Number(match[1]),'Unexpected recorded body name '+move[2]);
        }
        move[2]='DRNative'+native;
      }
      for(const gesture of gestures){
        const original=gesture[2],slot=binding.curves.get(original);
        assert(slot,'Missing original correction '+original);
        scheduled.add(original);gesture[2]=className(slot);
      }
    }
    const raw=JSON.stringify(rows);expectedPages.set(name,sha(raw));return rows;
  }
  const entries=source.map(e=>{
    const name=e.name.toLowerCase();
    if(required.delete(name))return member(e.name,runtime(name,text(e),id,!!banks.specialId));
    if(name==='replay\\layer116-tracks.sqf' && banks.specialId)return member(e.name,JSON.stringify(transform(name,JSON.parse(unpack(e)))));
    if(/^replay\\moves\\\d+\.sqf$/.test(name))return page(e.name,transform(name,JSON.parse(expandPage(unpack(e)))));
    return e;
  });
  for(const [index,bytes] of banks.pages){
    const name='replay\\moves\\'+index+'.sqf';
    added.push(page(name,transform(name,JSON.parse(bytes))));
  }
  assert.equal(required.size,0,'Missing required replay code '+[...required]);
  assert(!source.some(e=>e.name.toLowerCase()==='stringtable.xml'),'Input needs an explicit string table merge');
  const terms=[];
  for(const [slot,{file}] of binding.classes){
    for(const [mode,root] of mounts)terms.push(key(keyName(slot,mode),root+world+'\\'+file));
  }
  for(const [file,bytes] of binding.files)added.push(member(file,bytes));
  added.push(member('stringtable.xml',xml(terms)));
  return {entries:entries.concat(added),binding,expectedPages,scheduled};
}

function verifyNative(file,world,model){
  const entries=new Map(openPbo(file).map(e=>[e.name.toLowerCase(),e]));
  const table=text(entries.get('stringtable.xml')),keys=new Map();
  for(const m of table.matchAll(/<Key ID="([^"]+)"><Original>([^<]+)<\/Original><\/Key>/g)){
    assert(!keys.has(m[1]));keys.set(m[1],m[2]);
  }
  assert.equal(keys.size,model.binding.classes.size*mounts.length);
  assert.equal([...entries.keys()].filter(n=>n.endsWith('.rtm')).length,model.binding.files.size);
  for(const [file,bytes] of model.binding.files){
    const item=entries.get(file);assert(item,'Missing native animation '+file);
    assert(unpack(item).equals(bytes),'Changed native animation '+file);
  }
  for(const [slot,{file,mask}] of model.binding.classes){
    assert.equal(slot[0],mask[0]);
    for(const [mode,root] of mounts)assert.equal(keys.get(keyName(slot,mode)),root+world+'\\'+file);
  }
  for(const [name,hash] of model.expectedPages){
    const compiled=entries.get(name+'c');
    const raw=compiled?decodeNativePage(unpack(compiled)):expandPage(unpack(entries.get(name)));
    let rows=JSON.parse(raw);if(rows[0]==='M366')rows=decodeMoves(rows);
    assert.equal(sha(JSON.stringify(rows)),hash,'Changed timing or schedule '+name);
  }
  const sqm=text(entries.get('mission.sqm'));
  assert(sqm.includes('"DRPortableDirect"')&&!legacyAddons.test(sqm),'Exported mission names an addon that does not exist');
}

async function pack(input,options={}) {
  const {bankDir,threads=6,verifyOnly=false,geometryOnly=false,reuseDataFile}=options;
  const source=fs.realpathSync(input),filename=path.basename(source);
  assert(/^[^.]+\.[a-z0-9_-]+\.pbo$/i.test(filename),'Keep original mission.Terrain.pbo name');
  const world=filename.split('.').at(-2),dir=path.resolve(options.dir||path.join(path.dirname(source),'Portable replays')),dest=path.join(dir,filename);
  if(!verifyOnly)assert(!fs.existsSync(dest),'Output exists: '+dest);
  const original=openPbo(source),banks=loadBanks(discover(source,bankDir,original));
  // Legacy mission conversions carry their own UI scripts. Upgrade the known
  // 3.6.5 set as a unit so customized or unrelated mission interfaces survive.
  const menus=['camera','hud','lighting','manual-camera','navigation','portrait-ui','studio-layout'];
  const entries=new Map(original.map(e=>[e.name.toLowerCase(),e]));
  const menuEntries=menus.map(name=>entries.get('replay\\'+name+'.sqf'));
  if(menuEntries.every(Boolean)){
    const previous=menuEntries.map(e=>unpack(e).toString('utf8').replace(/\r\n/g,'\n')).join('\0');
    if(sha(previous)==='bcc64c0ff506ba0be3e898da56850f4a65c42a2423dbe586695a212506dad029'){
      for(const [i,e] of menuEntries.entries()){
        const file=path.join(__dirname,'../../runtime/replay',menus[i]+'.sqf');
        original[original.indexOf(e)]=member(e.name,fs.readFileSync(file));
      }
    }
  }
  return exportEntries({source,filename,original,banks,sourceSha256:digest(source)},options);
}

async function exportEntries({source,filename,original,banks,sourceSha256},options={}) {
  const {threads=6,verifyOnly=false,geometryOnly=false,reuseDataFile}=options;
  const world=filename.split('.').at(-2),dir=path.resolve(options.dir||path.join(path.dirname(source),'Portable replays')),dest=path.join(dir,filename);
  if(!verifyOnly)assert(!fs.existsSync(dest),'Output exists: '+dest);
  const id=sha('DR-direct-v1:'+sourceSha256+':'+banks.bankHash);
  const model=rewrite(original,banks,id,world);
  function attest(f){
    verifyNative(f,world,model);
    const data=verify(source,f,original);
    if(!geometryOnly)assert(data.pboBytes<=cap,'Native file exceeds standard transfer cap: '+data.pboBytes);
    return {file:filename,bytes:data.pboBytes,sha256:data.sha256,sourceSha256,bankSha256:banks.bankHash,
      sourceCurves:model.binding.curves.size,scheduledCurves:model.scheduled.size,nativeFiles:model.binding.files.size,slots:model.binding.counts,
      nativeSchedules:model.expectedPages.size,replayDataPages:data.originalDataPages,replayDataBytes:data.originalDataBytes};
  }
  if(verifyOnly)return attest(dest);
  // Producers can reuse previously verified compressed representations of unchanged data pages.
  // The full source is compared again after writing the output even when a cache is supplied.
  let entries;
  if(reuseDataFile){
    const existing=openPbo(reuseDataFile).filter(e=>pageData(e.name.toLowerCase()));
    const remaining=model.entries.filter(e=>!pageData(e.name.toLowerCase()));
    entries=(await compactEntries(remaining,{threads})).concat(existing);
  }else {
    const compressed=await compactEntries(model.entries,{threads});
    // Use the same member order for a fresh export and an export reusing verified data pages.
    entries=compressed.filter(e=>!pageData(e.name.toLowerCase()))
      .concat(compressed.filter(e=>pageData(e.name.toLowerCase())));
  }
  if(fileBudget(entries)>cap && !geometryOnly){
    const {compactToCap}=require('./cap-pack.cjs');
    entries=await compactToCap(entries,{cap,threads});
  }
  const bytes=fileBudget(entries);
  if(!geometryOnly)assert(bytes<=cap,'Output measures '+bytes+' bytes, exceeds '+cap);
  fs.mkdirSync(dir,{recursive:true});
  const tmp=path.join(dir,'.dreplay-'+randomUUID()+'.partial');
  try{
    assert.equal(savePbo(tmp,entries),bytes);
    const receipt=attest(tmp);
    const lock=dest+'.publish-lock',fd=fs.openSync(lock,'wx');
    try{assert(!fs.existsSync(dest),'Output exists: '+dest);fs.renameSync(tmp,dest);}
    finally{fs.closeSync(fd);fs.rmSync(lock,{force:true});}
    return receipt;
  }finally{fs.rmSync(tmp,{force:true});}
}
module.exports={pack,exportEntries};
