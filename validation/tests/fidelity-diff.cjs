'use strict';
// The fidelity diff against synthetic input. No game, no recording: the recording
// is a track object and the report is text, so every branch of the comparison is
// proved without a client.
const assert = require('node:assert/strict');
const diff = require('../fidelity-diff.cjs');

let checks = 0;
function check(name, callback) {
    callback();
    checks += 1;
    console.log('PASS: ' + name);
}

function line(t, id, pos, stance, anim, life, yaw, pitch, wantStance, wantAnim, wantLife) {
    return 'FID|' + t + '|' + id + '|' + pos.map(value => Math.round(value * 100)).join(',')
        + '|' + stance + '|' + anim + '|' + life + '|' + yaw + ',' + pitch
        + '|' + wantStance + '|' + wantAnim + '|' + wantLife;
}

function recording(actors, durationMs) {
    return { file: 'synthetic.pbo', durationMs, actors: new Map(actors) };
}

check('a line is parsed, centimetres become metres, and angles become a direction', () => {
    const parsed = diff.parseLine('13:00:01 "FID|1500|4|1536035,1145529,857|S|amovpercMstpSnonWno|A|-171,-4|S|amovpercMstpSnonWno|A"');
    assert.equal(parsed.t, 1500);
    assert.equal(parsed.id, 4);
    assert.deepEqual(parsed.pos, [15360.35, 11455.29, 8.57]);
    assert.equal(parsed.stance, 'S');
    assert.equal(parsed.wantLife, 'A');
    assert.ok(parsed.eye[1] < -0.9, 'yaw of -171 degrees points near -Y');
    assert.ok(parsed.eye[0] < 0, 'yaw of -171 degrees points slightly -X');
});

check('the header and end lines are not samples, and a cut line is counted', () => {
    const parsed = diff.parseFidLines([
        'FID|limit|interval=1|perTick=5|sweep=50|linesPerSecond=5',
        line(1000, 1, [1, 2, 3], 'S', 'amovperc', 'A', 0, 0, 'S', 'amovperc', 'A'),
        'FID|end|lines=1|seconds=2|skipped=0',
        '14:00:00 "FID|2000|2|1,2',
    ].join('\n'));
    assert.equal(parsed.samples.length, 1);
    assert.equal(parsed.cut, 1);
});

check('a sample at the recorded instant matches exactly', () => {
    const track = { id: 1, class: 'B_Soldier_F', name: 'A', samples: [{ t: 1000, pos: [10, 20, 3], eye: [0, 1, 0] }] };
    const parsed = diff.parseFidLines(line(1000, 1, [10, 20, 3], 'S', 'amovperc', 'A', 0, 0, 'S', 'amovperc', 'A'));
    const summary = diff.compare(recording([[1, track]], 5000), parsed);
    assert.equal(summary.samples, 1);
    assert.equal(summary.compared, 1);
    assert.equal(summary.position.p95, 0);
    assert.equal(summary.anim.share, 1);
    assert.equal(summary.stance.share, 1);
    assert.equal(summary.life.share, 1);
    assert.deepEqual(summary.missing, []);
    assert.deepEqual(summary.extra, []);
    assert.ok(summary.eye.max < 0.001);
    assert.ok(diff.verdictRows(summary).every(row => row.ok));
});

check('a sample far from any recorded sample is a coverage miss, not a position error', () => {
    const track = {
        id: 1, class: '', name: '',
        samples: [{ t: 1000, pos: [0, 0, 0], eye: [1, 0, 0] }, { t: 3000, pos: [20, 0, 0], eye: [1, 0, 0] }],
    };
    const parsed = diff.parseFidLines(line(2000, 1, [10, 0, 0], 'S', 'amovperc', 'A', 90, 0, 'S', 'amovperc', 'A'));
    const summary = diff.compare(recording([[1, track]], 4000), parsed);
    assert.equal(summary.compared, 0);
    assert.equal(summary.position.p95, null);
});

check('a sample near a recorded instant is weighed against the interpolation', () => {
    const track = {
        id: 1, class: '', name: '',
        samples: [{ t: 1000, pos: [0, 0, 0], eye: [1, 0, 0] }, { t: 3000, pos: [20, 0, 0], eye: [1, 0, 0] }],
    };
    const parsed = diff.parseFidLines(line(1100, 1, [1, 0, 0], 'S', 'amovperc', 'A', 90, 0, 'S', 'amovperc', 'A'));
    const summary = diff.compare(recording([[1, track]], 4000), parsed);
    assert.equal(summary.compared, 1);
    assert.ok(summary.position.p95 < 0.001);
});

check('a recording that does not correspond reports a large error and missing actors', () => {
    const track = { id: 1, class: 'B_Soldier_F', name: 'A', samples: [{ t: 1000, pos: [0, 0, 0], eye: [0, 1, 0] }] };
    const other = { id: 2, class: 'B_Soldier_F', name: 'B', samples: [{ t: 1000, pos: [500, 500, 0], eye: [0, 1, 0] }] };
    const parsed = diff.parseFidLines([
        line(1000, 1, [500, 500, 0], 'S', 'amovperc', 'A', 0, 0, 'S', 'amovperc', 'A'),
        line(1000, 9, [0, 0, 0], 'S', 'amovperc', 'A', 0, 0, 'S', 'amovperc', 'A'),
    ].join('\n'));
    const summary = diff.compare(recording([[1, track], [2, other]], 5000), parsed);
    assert.ok(summary.position.max > 600, 'the mismatched actor is hundreds of metres out');
    assert.deepEqual(summary.missing, [2]);
    assert.deepEqual(summary.extra, [9]);
    const rows = diff.verdictRows(summary);
    assert.equal(rows.find(row => row.check === 'fidelity position p95').ok, false);
    assert.equal(rows.find(row => row.check === 'fidelity actors').ok, false);
});

check('a sample outside every recorded track is a coverage miss, not an error', () => {
    const track = { id: 1, class: '', name: '', samples: [{ t: 1000, pos: [0, 0, 0], eye: null }] };
    const parsed = diff.parseFidLines(line(60000, 1, [100, 100, 0], 'S', 'amovperc', 'A', 0, 0, 'S', 'amovperc', 'A'));
    const summary = diff.compare(recording([[1, track]], 90000), parsed);
    assert.equal(summary.compared, 0);
    assert.equal(summary.position.p95, null);
    assert.equal(summary.eye.samples, 0);
});

check('a clamped gaze is stated as a cap, not as a tracking failure', () => {
    const track = { id: 1, class: '', name: '', samples: [{ t: 1000, pos: [0, 0, 0], eye: [0, 1, 0] }] };
    // The engine looks 90 degrees away from the recorded forward.
    const parsed = diff.parseFidLines(line(1000, 1, [0, 0, 0], 'S', 'amovperc', 'A', 90, 0, 'S', 'amovperc', 'A'));
    const summary = diff.compare(recording([[1, track]], 5000), parsed);
    assert.ok(summary.eye.max > 60);
    assert.match(diff.text(summary), /60 degree head-turn cap/);
});

check('a recorded expectation that is absent is not counted as a miss', () => {
    const track = { id: 1, class: '', name: '', samples: [{ t: 1000, pos: [0, 0, 0], eye: [0, 1, 0] }] };
    const parsed = diff.parseFidLines(line(1000, 1, [0, 0, 0], 'U', 'unconscious', 'U', 0, 0, '-', '', 'U'));
    const summary = diff.compare(recording([[1, track]], 5000), parsed);
    assert.equal(summary.stance.checks, 0);
    assert.equal(summary.anim.checks, 0);
    assert.equal(summary.life.checks, 1);
    assert.equal(summary.life.share, 1);
});

check('two identical reports give identical summaries', () => {
    const track = { id: 1, class: '', name: '', samples: [{ t: 1000, pos: [1, 2, 3], eye: [0, 1, 0] }] };
    const report = line(1000, 1, [1.5, 2, 3], 'S', 'amovperc', 'A', 4, 2, 'S', 'amovperc', 'A');
    const first = diff.compare(recording([[1, track]], 5000), diff.parseFidLines(report));
    const second = diff.compare(recording([[1, track]], 5000), diff.parseFidLines(report));
    assert.deepEqual(first, second);
});

console.log('fidelity-diff test: ' + checks + ' checks passed');
