'use strict';

const assert = require('node:assert/strict');
const crypto = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { Worker, workerData, isMainThread, parentPort } = require('node:worker_threads');
const { exportEntries } = require('./portable/lib/direct.cjs');
const { names, member, unpack } = require('./portable/lib/pbo-runtime.cjs');
const { digest } = require('./portable/lib/sources.cjs');
const { prepareData } = require('./portable/lib/prepare-data.cjs');
const readFalls = require('./bake/falls.cjs');

function filesIn(dir, prefix = '') {
    return fs.readdirSync(dir, { withFileTypes: true }).sort((a,b) => a.name.localeCompare(b.name, 'en')).flatMap(entry => {
        const file = path.join(dir, entry.name);
        const name = prefix + entry.name;
        if (entry.isDirectory()) return filesIn(file, name + '\\');
        assert(entry.isFile(), 'Unexpected file type in exporter workspace');
        return [{ name, file }];
    });
}

function missionName(source, metadata, session, hash) {
    const utc = /^(\d{4})-(\d{1,2})-(\d{1,2})-(\d{1,2})-(\d{1,2})-(\d{1,2})(?:-|_)/.exec(path.basename(source));
    const fromHeader = Array.isArray(metadata.utc) && metadata.utc.length>=6 &&
        metadata.utc.slice(0,6).every((v,i)=>Number.isInteger(v) && v>=(i<=2?1:0) && v<=[9999,12,31,23,59,60][i]);
    const fields = fromHeader ? metadata.utc.slice(0,6) : utc ? utc.slice(1) : [];
    const date = fields.map(x=>String(x).padStart(2,'0'));
    const when = date.length ? date.slice(0,3).join('-') + '_' + date.slice(3).join('-') + 'Z_' : '';
    const mission = metadata.mission.replace(/[^a-zA-Z0-9_-]+/g, '_').slice(0,72) || 'Mission';
    assert(/^[a-zA-Z0-9_]{1,80}$/.test(metadata.world), 'Invalid terrain');
    return when + mission + '_S' + String(session).padStart(2,'0') + '_' + hash.slice(0,12) + '.' + metadata.world + '.pbo';
}

async function bakeGroups(raw, staging, groups) {
    // Create the common parent before workers race to create their own page folders on Windows.
    fs.mkdirSync(path.join(staging,'animation'), {recursive:true});
    const cores = os.availableParallelism();
    // Each worker opens the installed native animation PBO and caches decoded clips.
    const memorySlots = Math.max(1, Math.floor((os.freemem() - 1024**3) / (768 * 1024**2)));
    const concurrency = Math.max(1, Math.min(cores-1, 4, memorySlots, groups));
    let next = 0, complete = 0;
    const workers = [];
    async function processGroups() {
        const worker = new Worker(__filename, { workerData: { raw, staging } });
        workers.push(worker);
        while (next < groups) {
            const group = next++;
            await new Promise((resolve,reject) => {
                const done = message => { clean(); message.error ? reject(new Error(message.error)) : resolve(); };
                const fail = error => { clean(); reject(error); };
                const stopped = code => fail(new Error('Animation worker stopped with exit code ' + code));
                function clean() { worker.off('message',done); worker.off('error',fail); worker.off('exit',stopped); }
                worker.once('message',done); worker.once('error',fail); worker.once('exit',stopped);
                worker.postMessage(group);
            });
            console.log('Animation pages ' + (++complete) + '/' + groups);
        }
    }
    try { await Promise.all(Array.from({length:concurrency},processGroups)); }
    finally { await Promise.all(workers.map(worker => worker.terminate())); }
}

function fallsFor(entries) {
    const cues = new Map();
    for (const f of readFalls(entries, unpack)) {
        const settled = f.recovery ? f.clips[0] : f.clips.find(([t,c]) => t <= f.start + 5000 && c.includes('uncon_anim')) ??
            f.clips.find(([,c]) => c === 'unconscious' || c.includes('incapacitat'));
        const span = f.recovery ? 650 : f.stance === 'PRONE' ? 350 : f.stance === 'CROUCH' ? 690 : 850;
        const hold = settled || f.death ? 0 : 360;
        const end = Math.min(f.end + hold, settled ? Math.max(f.start + span, settled[0]) + 360 : Infinity);
        if (!cues.has(f.id)) cues.set(f.id, []);
        cues.get(f.id).push([f.start, Number.isFinite(end) ? end : 2147483647, span, f.from, settled?.[1] || (f.death ? 'DeadState' : 'UnconsciousReviveDefault'), hold, f.recovery ? 'recovery' : f.death ? 'death' : 'down']);
    }
    return [...cues].map(([id,rows])=>[id,rows.sort((a,b)=>a[0]-b[0])]);
}

// A truncated log ends at the last heartbeat. Milliseconds are recording time.
function clock(ms) {
    const total = Math.max(0, Math.floor(Number(ms) / 1000));
    const part = n => String(n).padStart(2,'0');
    return part(Math.floor(total/3600)) + ':' + part(Math.floor(total%3600/60)) + ':' + part(total%60);
}

// Receipt fields that only a truncated capture carries. A complete log adds none,
// so its receipt keeps every key it had before.
function truncationFields(quality) {
    if (!quality || quality.truncated !== true) return {};
    return {truncated:true, endedAtMs:quality.endedAtMs, reason:quality.reason};
}

// The manifest is one SQF array written by the exporter. Split it at top-level
// commas only, so a warning string that holds a comma or a bracket stays one
// field. A field keeps its source text; the revision is unquoted by the caller.
function manifestFields(text) {
    const body = String(text).trim();
    if (body[0] !== '[' || body[body.length-1] !== ']') return [];
    const fields = [];
    let depth = 0, start = 1;
    for (let i=1; i<body.length-1; i++) {
        const c = body[i];
        if (c === '"') {
            i++;
            while (i < body.length-1) {
                if (body[i] === '"') {
                    if (body[i+1] === '"') { i += 2; continue; }
                    break;
                }
                i++;
            }
        } else if (c === '[') depth++;
        else if (c === ']') depth--;
        else if (c === ',' && depth === 0) { fields.push(body.slice(start, i)); start = i+1; }
    }
    fields.push(body.slice(start, body.length-1));
    return fields.map(field => field.trim());
}

// The runtime revision the exporter appended as element 11, or empty for an
// older manifest that holds no revision.
function manifestRevision(file) {
    if (!fs.existsSync(file)) return '';
    const fields = manifestFields(fs.readFileSync(file, 'utf8'));
    if (fields.length < 12) return '';
    const field = fields[11];
    if (field.length < 2 || field[0] !== '"' || field[field.length-1] !== '"') return '';
    return field.slice(1, -1).replace(/""/g, '"');
}

function qualityWarnings(quality, messages, entities) {
    const warnings = [];
    const total = Number(entities);
    if (!quality) warnings.push('source quality summary unavailable');
    else {
        const truncated = quality.truncated === true && Number.isFinite(Number(quality.endedAtMs));
        if (!quality.complete && truncated) {
            warnings.push('The log ends at ' + clock(quality.endedAtMs) + ' without an end marker. The replay covers up to that time.' +
                ((messages||[]).some(message => /^Legacy fallback/.test(message)) ? ' The replay holds ' + (Number.isFinite(total) ? total : 0) + ' entities.' : ''));
        } else if (!quality.complete) warnings.push('The log has no clean end marker. Take the log after the round ends. The replay holds ' + (Number.isFinite(total) ? total : 0) + ' entities.');
        for (const field of ['sequenceGaps','sequenceConflicts','sequencePrecisionPackets','serverDropped','ownerDropped','malformed']) {
            if (Number(quality[field])>0) warnings.push(field+'='+quality[field]);
        }
    }
    for (const message of messages||[]) {
        if (/^(Incomplete state revisions|Legacy fallback)/.test(message)) warnings.push(message);
    }
    return warnings;
}

async function build(rawMission, source, destination, staging, session) {
    const report = JSON.parse(fs.readFileSync(path.join(rawMission, 'export-report.json'),'utf8'));
    const sourceSha256 = digest(source);
    const filename = missionName(source, report, session, sourceSha256);
    if (fs.existsSync(path.join(destination,filename))) throw new Error('Output already exists: ' + filename + '. Choose another destination.');
    const reportPath = path.join(destination,filename + '.json');
    if (fs.existsSync(reportPath)) throw new Error('A verification report already exists for ' + filename + '. Choose another destination.');
    const raw = path.join(rawMission,'replay');
    // The exporter wrote the stamp into the manifest it owns; this is the only
    // place the receipt needs it, so no second reader of version.sqf exists.
    const runtimeRevision = manifestRevision(path.join(raw,'manifest.sqf'));
    const groups = Math.max(1,Math.ceil(report.durationMs/240000));
    await bakeGroups(raw,staging,groups);
    const entries = filesIn(raw,'replay\\').filter(e => /^replay\\(?:chunks\\|state-blocks\\|manifest\.sqf$|state-layouts\.sqf$|mission-objects\.sqf$|building-states\.sqf$)/.test(e.name));
    const generated = [];
    for (const name of ['replay\\manifest.sqf','replay\\state-layouts.sqf']) {
        const index = entries.findIndex(e => e.name === name);
        assert(index >= 0, 'Missing replay header ' + name);
        entries[index] = member(name,unpack(entries[index]));
    }
    const title = (report.mission + ' - Round ' + session).replace(/[\u0000-\u001f\u007f"#\\]/g,' ').slice(0,150);
    for (const template of filesIn(path.join(__dirname,'runtime'))) {
        let body = fs.readFileSync(template.file,'utf8');
        if (template.name === 'mission.sqm' || template.name === 'description.ext') body = body.replace('REPLAY_TITLE', () => title);
        if (template.name === 'init.sqf') body = 'BRP_bakeGroups=' + groups + ';\n' + body;
        generated.push(member(template.name,body));
    }
    const banks = { items:[],pages:[],specialId:'' };
    const hash = crypto.createHash('sha256');
    const laws = new Map(), used = new Set(), recorded = new Set(), gestures = new Set();
    for (let g=0; g<groups; g++) {
        const folder = path.join(staging,'animation',String(g));
        const group = JSON.parse(fs.readFileSync(path.join(folder,'result.json')));
        const pages = JSON.parse(fs.readFileSync(path.join(folder,'page.sqf')));
        for (const [, [moves]] of pages) for (const move of moves) move[2] = move[2].replace(/^DR365N/,'DR365B0N');
        generated.push(member('replay\\moves\\' + g + '.sqf',JSON.stringify(pages)));
        for (const name of group.recorded) recorded.add(name);
        for (const name of group.gestures) gestures.add(name);
        for (const index of group.used) used.add(names[index]);
        for (const [id, times] of group.laws) {
            if (!laws.has(id)) laws.set(id, []);
            for (const row of times) laws.get(id).push(row);
        }
        for (const [index, def] of group.defs.entries()) {
            const bytes = unpack({name:def.file,body:fs.readFileSync(path.join(folder,index+'.bin')),method:def.raw?0x43707273:0,raw:def.raw});
            const mask = def.wide ? 'Stance' : 'Upper';
            banks.items.push({id:def.name,mask,bytes});
            hash.update(mask + ':' + def.name + ':' + bytes.length + ':').update(bytes);
        }
    }
    banks.bankHash = hash.digest('hex');
    generated.push(member('replay\\fall-cues.sqf',JSON.stringify(fallsFor(entries))));
    generated.push(member('replay\\stance-times.sqf',JSON.stringify([...laws])));
    console.log('Compressing and checking every replay page and animation');
    const threads = Math.max(1,Math.min(os.availableParallelism()-1,6));
    const rawReplayBytes = entries.reduce((sum,e)=>sum+(e.file ? fs.statSync(e.file).size : unpack(e).length),0);
    const compact = await prepareData(entries,threads);
    const receipt = await exportEntries({source,filename,original:compact.concat(generated),banks,sourceSha256},{dir:destination,threads});
    receipt.rawReplayBytes = rawReplayBytes;
    receipt.sourceWarnings = report.warnings;
    receipt.sourceQuality = report.sourceQuality;
    // Only a truncated capture carries these keys, so a complete log keeps its receipt unchanged.
    Object.assign(receipt, truncationFields(report.sourceQuality));
    receipt.terrain = report.world;
    receipt.session = session;
    receipt.durationMs = report.durationMs;
    receipt.runtimeRevision = runtimeRevision;
    receipt.correctionStates = [...used].sort();
    receipt.originalPlaybackStates = [...recorded].filter(s => !used.has(s.toLowerCase())).sort();
    receipt.recordedGestures = [...gestures].sort();
    // A report is useful even when the selected destination only accepts PBOs; Arma ignores .json.
    fs.writeFileSync(reportPath, JSON.stringify(receipt,null,2) + '\n', {flag:'wx'});
    console.log('Verified ' + path.join(destination,filename) + ' (' + receipt.bytes.toLocaleString('en-US') + ' bytes)');
    if (runtimeRevision) console.log('Runtime revision ' + runtimeRevision);
    const warnings = qualityWarnings(report.sourceQuality, report.warnings, report.entities);
    if (warnings.length) console.log('SOURCE_QUALITY_WARNING Round ' + session + ' - ' + warnings.join(', '));
    for (const warning of report.warnings || []) console.log('Recording note: ' + warning);
    return receipt;
}

if (!isMainThread) {
    const { bake } = require('./bake/bake.cjs');
    parentPort.on('message', group => {
        try { bake(workerData.raw,workerData.staging,group); parentPort.postMessage({done:true}); }
        catch (error) { parentPort.postMessage({error:error.message}); }
    });
} else if (require.main === module) {
    const [raw, source, destination, staging, session, game] = process.argv.slice(2);
    process.env.BELLUM_POSE_GAME = game;
    build(raw,source,destination,staging,Number(session)).catch(error => {console.error(error.stack);process.exitCode=1;});
}
module.exports = { build, missionName, qualityWarnings, truncationFields };
