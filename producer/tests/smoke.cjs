'use strict';
// Run with Node 22+ and PowerShell 7 (pwsh) or Windows PowerShell, plus a local copy of Arma 3.
// The fixture is generated from synthetic recorder rows. No live mission is required.
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const zlib = require('node:zlib');
const {spawnSync} = require('node:child_process');
const assert = require('node:assert/strict');
const {parseData} = require('../bake/lib/sqf-data.cjs');
const {openPbo,unpack,expandPage,sha} = require('../portable/lib/pbo-runtime.cjs');
const {decodeNativePage} = require('../portable/lib/native-carrier.cjs');

// Windows ships powershell.exe; other hosts install PowerShell 7 as pwsh. A host
// that is installed and then fails must still fail the suite, so only a machine
// with neither executable skips.
function powerShellHost() {
    for (const program of ['powershell.exe','pwsh'])
        if (!spawnSync(program,['-NoProfile','-Command','exit 0'],{encoding:'utf8',windowsHide:true}).error) return program;
    return null;
}
const host = powerShellHost();
if (!host) {
    console.log('SKIP: no PowerShell host is installed, so the producer smoke test cannot run on this machine.');
    return;
}
console.log('PowerShell host: '+host+'.');
const sharedPrefix = 'QA_'+'x'.repeat(45);

const vehicleLayouts = [32,96,97,104,107,256].map(n=>[
    Array.from({length:n},(_,i)=>i<n-3?'channel_'+i:['brd:door','bru:canopy','brg:gear'][i-n+3]),
    Array.from({length:n},(_,i)=>i*19-500)
]);
function session(name) {
    const chars = s => [...s].map(c=>c.codePointAt(0));
    const state = [true,0,'HEALTHY','STAND','amovpercmstpsraswrfldnon',false,false,false,false,false,-1,[],
        'arifle_MX_F','arifle_MX_F','Single',false,false,true,false,false,true,false,false,-1,'TEST_medicalGesture'];
    const chunks = JSON.stringify(state).match(/.{1,128}/g);
    const rows = [
        ['session',2,chars('VR'),chars(name),8192,[2026,1,2,3,4,5,6],0.5,true],
        ['replaySchema',1,0.1,15000,2],
        ['entity',0,0,0,1,chars('Test subject'),chars('B_Soldier_F'),true],
        ...chunks.map((chunk,i)=>['rs',0,0,3,1,0,i,chunks.length,chars(chunk)])
    ];
    for (let t=0; t<=1000; t+=100) rows.push(['rm',t,0,12000+t,12000,0,1000,0,0,0,10000,0,0,0,10000,0,10000,0,t,-1,1000,0,9000,-4400,1000,0]);
    for (const [index,suffix] of ['_alpha','_beta'].entries()) {
        const id=index+1;
        rows.push(['entity',0,id,1,1,chars(sharedPrefix),chars(sharedPrefix),false]);
        const identity = JSON.stringify([sharedPrefix+suffix,'Label '+suffix,'2:'+id]);
        rows.push(['rs',0,id,3,1,4,0,1,chars(identity)]);
        rows.push(['rm',100,id,12000,12000,0,0,0,0,0,10000,0,0,0,10000,0,10000,0]);
    }
    for (const [i,pair] of vehicleLayouts.entries()) {
        const parts=JSON.stringify(pair).match(/.{1,128}/g);
        parts.forEach((s,p)=>rows.push(['rs',200+i*100,1,3,10+i,5,p,parts.length,chars(s)]));
    }
    rows.push(['end',16000,0]);
    return rows.map((row,i)=>'BAR1|'+JSON.stringify([i,row])).join('\n')+'\n';
}
function run(input,destination,number) {
    const args = ['-NoProfile','-ExecutionPolicy','Bypass','-File',path.join(__dirname,'..','Convert-Replay.ps1'),
        '-InputPath',input,'-OutputDirectory',destination,'-Session',String(number)];
    if (process.argv[2]) args.push('-GameDirectory',process.argv[2]);
    return spawnSync(host,args,{encoding:'utf8',windowsHide:true});
}
function page(entries,name) {
    const raw = unpack(entries.get(name));
    return raw.toString() === '/*DR366*/[]' ? decodeNativePage(unpack(entries.get(name+'c'))) : expandPage(raw);
}
assert.deepEqual(parseData('["file\\new","a""b",""]'),['file\\new','a"b','']);
const scratch = fs.mkdtempSync(path.join(os.tmpdir(),'DrewskiReplayProducerTest-'));
try {
    const input = path.join(scratch,'multi-round.rpt.gz');
    const destination = path.join(scratch,'verified exports');
    fs.writeFileSync(input,zlib.gzipSync(session('Synthetic One')+session('Synthetic Two')));
    const result = run(input,destination,2);
    assert.equal(result.status,0,result.stderr||result.stdout);
    const files = fs.readdirSync(destination).filter(name=>name.endsWith('.pbo'));
    assert.equal(files.length,1);
    const pbo = path.join(destination,files[0]);
    const hash = sha(fs.readFileSync(pbo));
    const entries = new Map(openPbo(pbo).map(x=>[x.name,x]));
    assert.match(page(entries,'replay\\manifest.sqf').toString(),/Synthetic Two/);
    const layouts=parseData(page(entries,'replay\\state-layouts.sqf').toString());
    const runs=parseData(page(entries,'replay\\state-blocks\\0.sqf').toString());
    const pool=parseData(page(entries,'replay\\state-blocks\\pool0.sqf').toString());
    const states=runs.flatMap(row=>row[1]).map(v=>typeof v==='number'?pool[v]:v);
    for(const [names,values] of vehicleLayouts) {
        const id=layouts.findIndex(v=>JSON.stringify(v)===JSON.stringify(names));
        assert(id>=0,'Dropped vehicle layout: '+names.length);
        assert(states.some(v=>v[0]===true && v[1]===id && JSON.stringify(v[2])===JSON.stringify(values)),'Lost phases: '+names.length);
    }
    console.log('Verified full vehicle names and values in the PBO at 32, 96, 97, 104, 107 and 256 channels.');
    const spawnRows = parseData(page(entries,'replay\\chunks\\0.sqf').toString())[6].map(pair=>pair[1]).filter(r=>r[0]==='e');
    const checkpoint = parseData(page(entries,'replay\\chunks\\1.sqf').toString())[3].map(b=>b[1]);
    for (const suffix of ['_alpha','_beta']) {
        for (const rows of [spawnRows,checkpoint]) assert(rows.some(r=>r[3]===sharedPrefix+suffix && r[4]==='Label '+suffix));
        assert(parseData(page(entries,'replay\\manifest.sqf').toString())[6].includes(sharedPrefix+suffix));
    }
    assert.match(page(entries,'mission.sqm').toString(),/"DRPortableDirect"/);
    const receipt = JSON.parse(fs.readFileSync(pbo+'.json'));
    assert.equal(receipt.sha256,hash);
    assert.equal(receipt.session,2);
    assert.equal(receipt.sourceQuality.complete,true);
    assert.equal(receipt.sourceQuality.sequenceGaps,0);
    assert(receipt.recordedGestures.includes('TEST_medicalGesture'));
    assert(receipt.nativeFiles>0 && receipt.replayDataPages>=5);
    assert.notEqual(run(input,destination,2).status,0,'Overwrite was accepted');
    assert.equal(sha(fs.readFileSync(pbo)),hash);
    // A wider valid layout must not weaken malformed-state validation.
    for(const [test,pair,expected] of [
        ['unpaired',[['a','b'],[1]],/count mismatch.*2 names, 1 phases/s],
        ['long-name',[['a'.repeat(257)],[1]],/Invalid animation name/],
        ['invalid-phase',[['a'],[1000000001]],/Invalid vehicle phase/],
        ['oversized',[Array(5000).fill('door_long_name'),Array(5000).fill(0)],/exceeds 65536/]
    ]){
        const fixture=path.join(scratch,test+'.rpt');
        const parts=JSON.stringify(pair).match(/.{1,128}/g);
        const rows=session('Malformed').trim().split('\n').map(s=>JSON.parse(s.slice(5))[1]);
        rows.splice(-1,0,...parts.map((s,i)=>['rs',900,1,3,99,5,i,parts.length,[...Buffer.from(s)]]));
        fs.writeFileSync(fixture,rows.map((row,i)=>'BAR1|'+JSON.stringify([i,row])).join('\n')+'\n');
        const failed=run(fixture,path.join(scratch,test),1);
        assert.notEqual(failed.status,0);
        assert.match((failed.stderr+failed.stdout).replace(/\s+/g,' '),expected);
    }
    console.log('PASS: invalid counts, oversized states, excessive names and invalid phases rejected.');
    const missing = run(input,path.join(scratch,'absent'),3);
    assert.notEqual(missing.status,0);
    assert.match(missing.stderr+missing.stdout,/Round 3 is missing/);
    console.log('PASS: selected compressed round, 10 Hz motion, mixed gesture, verified portable PBO, overwrite refusal and missing round.');
} finally {
    if (path.dirname(scratch)!==path.resolve(os.tmpdir()) || !/^DrewskiReplayProducerTest-[\w-]+$/.test(path.basename(scratch))) throw Error('Unexpected scratch path');
    fs.rmSync(scratch,{recursive:true,force:true});
}
