// Verify the converter's decoded archive for RecorderSmoke.VR against its RPT.
// Usage: node check-capture.cjs server.rpt exported.aar.gz
'use strict';
const fs = require('node:fs');
const zlib = require('node:zlib');
const assert = require('node:assert/strict');
const [rpt, archive] = process.argv.slice(2);
if (!rpt || !archive) throw new Error('Supply the smoke test RPT and its converted AAR archive.');
const log = fs.readFileSync(rpt, 'utf8');
const actors = log.match(/DRQA_ACTORS\|(true|false)\|(\d+)\|([^|]+)\|(\d+)\|([^"\r\n]+)/);
assert.ok(actors && log.includes('DRQA_DONE'), 'Engine fixture did not finish');
const [, ace, soldierId, soldierClass, vehicleId, vehicleClass] = actors;
const capabilities = Array.from(log.matchAll(/DREWSKI_CAPTURE_CAPS\|v2\|game=(\d+)\|build=(\d+)\|tickMs=(\d+)\|writer=(\w+)/g));
assert.equal(capabilities.length, 1, 'Expected one startup record in this single-round RPT');
const [,game,build,tickMs,writer] = capabilities[0];
assert.equal(Number(tickMs),100);
assert.equal(writer,'rpt');
const decoded = zlib.gunzipSync(fs.readFileSync(archive)).toString('utf8').trim().split(/\r?\n/).map(JSON.parse);
if (log.includes('DRQA_LONG_SHOT|')) {
    const field='DRQA_'+ 'A'.repeat(113);
    const identity=Buffer.from([field,field,field,field,'1'].join('|'),'ascii');
    const packed=[];
    for (let i=0; i<identity.length; i+=2) packed.push(identity[i]*128+(identity[i+1] || 0));
    const shot=decoded.find(row => row[0]==='s' && row[3]===812345);
    assert.ok(log.includes('""sx""') && shot,'Long shot did not survive the compact RPT writer');
    assert.deepEqual(shot.slice(4),[12000,12500,150,0,100,0,-1,...packed]);
}
assert.equal(decoded.find(row => row[0] === 'replaySchema')[2], 0.1);
const records = decoded.filter(row => row[0] === 'rs');
const revisions = new Map();
for (const [tag, ms, id, owner, revision, kind, index, count, bytes] of records) {
    const key = [ms, id, owner, revision, kind].join(',');
    if (!revisions.has(key)) revisions.set(key, { ms, id, kind, parts: Array(count).fill(null) });
    const { parts } = revisions.get(key);
    assert.equal(parts[index], null, 'Duplicate state fragment');
    parts[index] = bytes;
}
const states = Array.from(revisions.values(), row => {
    assert.ok(row.parts.every(part => Array.isArray(part)), 'Incomplete state fragment set');
    return { ...row, value: JSON.parse(String.fromCodePoint(...row.parts.flat())) };
}).sort((a,b) => a.ms - b.ms);
const visual = states.filter(row => row.kind === 0 && row.id === Number(soldierId));
const down = visual.find(row => row.value[2] === 'INCAPACITATED');
const up = visual.find(row => down && row.ms > down.ms && row.value[2] === 'HEALTHY');
assert.ok(down && up, 'Native life state transition missing from the recording');
assert.equal(down.value[5], true, 'Incapacitated life state did not set the unconscious field');
assert.equal(up.value[5], false, 'The unconscious field did not clear on recovery');
assert.ok(visual.some(row => row.value[10] === Number(vehicleId) && row.value[11][0].toLowerCase() === 'driver'), 'Missing recorded attachment to the driver seat');
assert.ok(states.some(row => row.kind === 0 && row.id === Number(vehicleId) && row.value[17] === true), 'Missing engine-on state');
assert.ok(decoded.some(row => row[0] === 'entity' && row[6] === vehicleClass), 'Vehicle class missing');
assert.ok(decoded.some(row => row[0] === 'entity' && row[6] === soldierClass), 'Soldier class missing');
const longNames = Array.from(log.matchAll(/DRQA_LONG\|(\d+)\|([^|]+)\|([^"\r\n]+)/g));
for (const [, id, intendedClass, intendedName] of longNames) {
    const identity = states.find(row => row.kind === 4 && row.id === Number(id))?.value;
    assert.deepEqual(identity?.slice(0,2),[intendedClass,intendedName]);
    const discovery = decoded.find(row => row[0] === 'entity' && row[2] === Number(id));
    assert.ok(discovery);
    if (intendedClass.length < 100) assert.equal(discovery[6],intendedClass);
}
if (longNames.length) {
    assert.equal(longNames.length,3);
    assert.equal(new Set(longNames.map(row => row[2])).size,3);
    assert.equal(new Set(longNames.map(row => row[2].slice(0,48))).size,1);
}
const inventories = states.filter(row => row.id === Number(soldierId) && row.kind === 1).map(row => JSON.stringify(row.value).toLowerCase());
if (ace === 'true') assert.ok(inventories.some(s => s.includes('ace_fielddressing')), 'ACE equipment missing');
const radio = log.match(/DRQA_RADIO\|([^"\r\n]+)/);
if (radio) assert.ok(inventories.some(s => s.includes(radio[1].toLowerCase())), 'TFAR backpack class missing');
const gesture = log.match(/DRQA_GESTURE\|([^|]+)\|([^"\r\n]+)/);
if (gesture) {
    assert.equal(gesture[1].toLowerCase(),gesture[2].toLowerCase(),'Engine never entered requested gesture');
    assert.ok(visual.some(row => row.value[24].toLowerCase() === gesture[2].toLowerCase()), 'Observed gesture missing');
}
assert.equal(decoded.findLast(row => row[0] === 'end')?.[2], 0, 'No complete loss-free server trailer');
console.log(JSON.stringify({
    archiveRecords: decoded.length, richMotion: decoded.filter(row => row[0] === 'rm').length,
    visualRevisions: visual.length, soldierClass, vehicleClass, downMs: down.ms, recoveryMs: up.ms,
    build: game + '.' + build, ace: ace === 'true',
    backpack: radio?.[1], observedGesture: gesture?.[2], longIdentifiers: longNames.map(row => row[2].length)
}));
