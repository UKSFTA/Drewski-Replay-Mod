'use strict';
// Checks the viewer log analyser against a synthetic log, a log with no
// timing lines, and a malformed record that must be skipped.
// Usage: node validation/tests/analyse-viewer-log.cjs

const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { parse } = require('../analyse-viewer-log.cjs');

const script = path.join(__dirname, '..', 'analyse-viewer-log.cjs');
const folder = fs.mkdtempSync(path.join(os.tmpdir(), 'viewer-log-'));

function write(name, lines) {
    const file = path.join(folder, name);
    fs.writeFileSync(file, lines.join('\r\n') + '\r\n');
    return file;
}

function run(file) {
    const result = spawnSync(process.execPath, [script, file], { encoding: 'utf8' });
    return { code: result.status, out: result.stdout, err: result.stderr };
}

const synthetic = write('synthetic.rpt', [
    ' 1:00:01 Starting playback',
    ' 1:00:05 Drewski Replay Mod viewer actors=24 active=12 outsideRange=6 rangeM=1200 fps=62 pitchDrawPeakMs=0.5',
    ' 1:00:05 Drewski Replay Mod timing t=5000 max ms [frame gap,total replay,event,actors,effects]=[40,120,15,9,4] native fallbacks=1',
    ' 1:00:05 Drewski Replay Mod animation t=5000 [sampled frames,native frames,native unchanged-phase frames,max native hold ms,transition requests]=[600,500,4,250,2]',
    'DREWSKI_WARMUP|ms=900',
    'DREWSKI_MISSILES|fallback=R_PG7_29',
    ' 1:00:10 Drewski Replay Mod viewer actors=24 active=10 outsideRange=8 rangeM=2400 fps=30 pitchDrawPeakMs=1.5',
    ' 1:00:10 Drewski Replay Mod timing t=10000 max ms [frame gap,total replay,event,actors,effects]=[10,80,5,3,1] native fallbacks=0',
    ' 1:00:10 Drewski Replay Mod animation t=10000 [sampled frames,native frames,native unchanged-phase frames,max native hold ms,transition requests]=[580,470,2,125,1]',
    'DREWSKI_MISSILES|paths=2|segments=8',
    ' 1:00:12 Mission ended'
]);

const found = parse(fs.readFileSync(synthetic, 'utf8'));
assert.equal(found.timing.length, 2, 'timing lines are parsed');
assert.equal(found.viewer.length, 2, 'viewer lines are parsed');
assert.equal(found.animations.length, 2, 'animation lines are parsed');
assert.deepEqual(Object.keys(found.timing[0].max), ['frame gap', 'total replay', 'event', 'actors', 'effects']);
assert.equal(found.viewer[1].fps, 30, 'fps is read');
assert.equal(found.tagged.get('DREWSKI_MISSILES'), 2, 'tagged lines are counted');
assert.equal(found.tagged.get('DREWSKI_WARMUP'), 1, 'the warmup line is counted');

const syntheticRun = run(synthetic);
assert.equal(syntheticRun.code, 0, 'a readable log with timing lines exits 0');
assert.match(syntheticRun.out, /timing samples: 2/);
assert.match(syntheticRun.out, /frame gap: max 40, p95 40/);
assert.match(syntheticRun.out, /lowest fps: 30/);
assert.match(syntheticRun.out, /range m: lowest 1200, highest 2400/);
assert.match(syntheticRun.out, /DREWSKI_MISSILES 2/);
assert.match(syntheticRun.out, /DREWSKI_WARMUP 1/);

const quiet = write('quiet.rpt', [
    ' 1:00:01 Drewski Replay Mod viewer actors=0 active=0 outsideRange=0 rangeM=0 fps=60 pitchDrawPeakMs=0',
    'DREWSKI_DUST|no CfgDustEffectsCar or CfgDustEffectsTank'
]);
const quietRun = run(quiet);
assert.equal(quietRun.code, 3, 'a log without timing lines exits 3');
assert.match(quietRun.out, /No timing lines/);

const broken = write('broken.rpt', [
    ' 1:00:01 Drewski Replay Mod timing t=1 max ms [frame gap,total replay,event,actors,effects]=[not,numbers,here,at,all]',
    'Drewski Replay Mod timing t=2 max ms [only two]=[1,2,3]',
    'Drewski Replay Mod viewer ',
    'Drewski Replay Mod viewer actors=fps=',
    ' 1:00:02 Drewski Replay Mod timing t=3000 max ms [frame gap,total replay,event,actors,effects]=[7,50,3,2,1] native fallbacks=0'
]);
const brokenFound = parse(fs.readFileSync(broken, 'utf8'));
assert.equal(brokenFound.timing.length, 1, 'only the well formed timing line is kept');
assert.ok(brokenFound.skipped >= 3, 'malformed records are counted as skipped');

const brokenRun = run(broken);
assert.equal(brokenRun.code, 0, 'a malformed line does not stop the run');
assert.match(brokenRun.out, /skipped: [3-9]/);
assert.match(brokenRun.out, /frame gap: max 7, p95 7/);

const missingRun = run(path.join(folder, 'absent.rpt'));
assert.equal(missingRun.code, 2, 'a missing file exits 2');
assert.match(missingRun.err, /Cannot read the log/);

fs.rmSync(folder, { recursive: true, force: true });
console.log('analyse-viewer-log: 4 cases pass');
