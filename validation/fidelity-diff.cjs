'use strict';
// Fidelity diff: does what playback produced match what the recording holds?
//
// Usage: node validation/fidelity-diff.cjs <replay.pbo> <report.rpt|log>
//        [--json] [--ceiling <m>] [--floor <share>]
//
// Exit 0 the diff ran and every stated limit held, 2 an input it cannot read,
// 4 a diff that reported a miss. The numbers are printed either way, so a run
// can be read as a measurement and not only as a pass.
//
// The recording is the ground truth: the replay's own chunk pages, decoded here
// with the repository's readers, not the converter's output. Position is the
// recorded world position at the sampled replay time, interpolated between the
// recorded samples the way playback interpolates it.
//
// The runtime writes one `FID|` line per sampled actor when BRP_fidelity is on:
//   FID|<t>|<id>|<px>,<py>,<pz>|<stance>|<anim>|<life>|<yaw>,<pitch>|<wantStance>|<wantAnim>|<wantLife>
// The first seven fields after the marker are the engine's state. The last three
// are the recorded state the runtime decoded, so stance, animation and life state
// weigh the engine against the recording. Position weighs the engine against the
// archive itself.

const fs = require('node:fs');
const path = require('node:path');
const { openPbo, unpack, expandPage } = require('../producer/portable/lib/pbo-runtime.cjs');
const { decodeNativePage } = require('../producer/portable/lib/native-carrier.cjs');

const REPO = path.join(__dirname, '..');
const MARKER = 'FID|';
// A played-back sample is weighed against a recorded sample only when it lands
// near one. Between recorded samples the recording states nothing, and playback
// interpolates, so a difference there is the recorder's sampling interval and not
// a playback fault. 250 ms covers the recorder's own tick jitter.
const NEAR_MS = 250;

// Stated limits, each set above the value the first measured run produced. See
// .omo/evidence/task-86-fidelity.md for the observed number and the margin.
const LIMITS = {
    positionP95: 0.20,
    animation: 0.90,
    stance: 0.95,
    life: 0.95,
};

function bad(message) {
    const error = new Error(message);
    error.code = 'FID_INPUT';
    throw error;
}

// ------------------------------------------------------------------ recording

function isVector(value) {
    return Array.isArray(value) && value.length === 3 && value.every(v => typeof v === 'number');
}

function resolve(value, vectors) {
    if (typeof value === 'number' && vectors !== undefined && value >= 0 && value < vectors.length) {
        return vectors[value];
    }
    return value;
}

// A chunk page carries the rows the runtime reads. `expandPage` restores the
// compacted columns; the run template then fills the fields a sample leaves out,
// which is the same merge `player.sqf` makes before it builds a track.
function mergeRun(template, columns, samples, start, vectors) {
    const rows = [];
    const base = template.map(value => resolve(value, vectors));
    for (const sample of samples) {
        if (!Array.isArray(sample)) continue;
        const row = base.slice();
        row[1] = start + (sample[1] || 0);
        columns.forEach((column, index) => {
            row[column] = resolve(sample[index + 2], vectors);
        });
        rows.push(row);
    }
    return rows;
}

function chunkPacket(buffer) {
    const text = buffer.toString('utf8');
    let packet;
    try {
        packet = JSON.parse(expandPage(buffer).toString('utf8'));
    } catch (error) {
        throw bad('a replay chunk page could not be read: ' + error.message);
    }
    if (!Array.isArray(packet) || packet.length < 8) throw bad('a replay chunk page is not a packet');
    if (packet[0] !== 'D362' && packet[0] !== 'BT83') {
        throw bad('a replay chunk page states an unknown schema: ' + String(packet[0]).slice(0, 16));
    }
    return packet;
}

// Every recorded sample of every actor, from the chunk pages and from the
// baseline and ahead rows a page carries.
function readRecording(file) {
    let entries;
    try {
        entries = openPbo(file);
    } catch (error) {
        throw bad(path.basename(file) + ' is not a replay PBO: ' + error.message);
    }
    const chunks = entries
        .filter(entry => /replay[\\/]chunks[\\/]\d+\.(sqfc|sqf)$/i.test(entry.name))
        .sort((left, right) => {
            const a = Number(left.name.match(/(\d+)\.(?:sqfc|sqf)$/i)[1]);
            const b = Number(right.name.match(/(\d+)\.(?:sqfc|sqf)$/i)[1]);
            return a - b;
        })
        .filter((entry, index, all) => {
            // A chunk holds a stub `.sqf` and a compiled `.sqfc`; read the
            // compiled one only, so a page is never counted twice.
            const number = entry.name.match(/(\d+)\.(?:sqfc|sqf)$/i)[1];
            return !all.some(other => other !== entry
                && other.name.match(/(\d+)\.(?:sqfc|sqf)$/i)[1] === number
                && /\.sqfc$/i.test(other.name));
        });
    if (chunks.length === 0) throw bad(path.basename(file) + ' holds no replay chunk pages');

    const actors = new Map();
    const note = (row) => {
        if (!Array.isArray(row) || row[0] !== 'm') return;
        const id = row[2];
        if (typeof id !== 'number') return;
        const position = isVector(row[11]) ? row[11] : row[3];
        if (!isVector(position)) return;
        const time = row[1];
        if (typeof time !== 'number') return;
        const entry = actors.get(id) || { id, class: '', name: '', samples: [] };
        entry.samples.push({ t: time, pos: position, eye: isVector(row[7]) ? row[7] : null });
        actors.set(id, entry);
    };
    const identify = (row) => {
        if (!Array.isArray(row) || row[0] !== 'e') return;
        const id = row[2];
        if (typeof id !== 'number') return;
        const entry = actors.get(id) || { id, class: '', name: '', samples: [] };
        if (typeof row[3] === 'string') entry.class = row[3];
        if (typeof row[4] === 'string') entry.name = row[4];
        actors.set(id, entry);
    };

    for (const entry of chunks) {
        const data = unpack(entry);
        const packet = chunkPacket(/\.sqfc$/i.test(entry.name) ? decodeNativePage(data) : data);
        const vectors = packet[1];
        const start = packet[2];
        for (const slot of packet[6] || []) {
            if (!Array.isArray(slot) || slot.length !== 2) continue;
            identify(slot[1]);
            note(slot[1]);
        }
        for (const group of packet[7] || []) {
            if (!Array.isArray(group) || group.length !== 2) continue;
            for (const run of group[1] || []) {
                if (!Array.isArray(run) || run.length !== 3) continue;
                if (!Array.isArray(run[0]) || !Array.isArray(run[1]) || !Array.isArray(run[2])) continue;
                for (const row of mergeRun(run[0], run[1], run[2], start, vectors)) note(row);
            }
        }
        for (const row of packet[8] || []) note(row);
        for (const row of packet[3] || []) note(row);
    }

    for (const entry of actors.values()) {
        entry.samples.sort((left, right) => left.t - right.t);
        const unique = [];
        for (const sample of entry.samples) {
            const last = unique[unique.length - 1];
            if (last !== undefined && last.t === sample.t) continue;
            unique.push(sample);
        }
        entry.samples = unique;
    }
    return { file: path.basename(file), durationMs: durationOf(entries), actors };
}

function durationOf(entries) {
    const manifest = entries.find(entry => entry.name.toLowerCase() === 'replay\\manifest.sqf');
    if (manifest === undefined) return null;
    const found = unpack(manifest).toString('utf8').match(/^\s*\[\s*1\s*,\s*"[^"]*"\s*,\s*"[^"]*"\s*,\s*(\d+)/);
    return found ? Number(found[1]) : null;
}

// ---------------------------------------------------------------- the samples

function number(text) {
    const value = Number(text);
    return Number.isFinite(value) ? value : null;
}

// One line of the runtime's report. The report may number the line and quote the
// string the mission logged, so the marker is found inside the line.
function parseLine(line) {
    const at = line.indexOf(MARKER);
    if (at < 0) return null;
    const fields = line.slice(at).replace(/["\s]+$/, '').split('|');
    if (fields[0] !== 'FID' || fields[1] === 'limit' || fields[1] === 'end') return null;
    if (fields.length < 11) return null;
    const t = number(fields[1]);
    const id = number(fields[2]);
    if (t === null || id === null) return null;
    const position = fields[3].split(',').map(number);
    if (position.length !== 3 || position.some(value => value === null)) return null;
    const eye = fields[7].split(',').map(number);
    const eyeVector = eye.length === 2 && eye.every(value => value !== null)
        ? [
            Math.sin(eye[0] * Math.PI / 180) * Math.cos(eye[1] * Math.PI / 180),
            Math.cos(eye[0] * Math.PI / 180) * Math.cos(eye[1] * Math.PI / 180),
            Math.sin(eye[1] * Math.PI / 180),
        ]
        : null;
    return {
        t,
        id,
        pos: position.map(value => value / 100),
        stance: fields[4].trim(),
        anim: fields[5].trim(),
        life: fields[6].trim(),
        eye: eyeVector,
        wantStance: fields[8].trim(),
        wantAnim: fields[9].trim(),
        wantLife: fields[10].trim(),
    };
}

function parseFidLines(text) {
    const samples = [];
    const census = new Set();
    let cut = 0;
    for (const line of String(text).split(/\r?\n/)) {
        if (!line.includes(MARKER)) continue;
        const at = line.indexOf(MARKER);
        const fields = line.slice(at).replace(/["\s]+$/, '').split('|');
        if (fields[1] === 'census') {
            for (const id of (fields[3] || '').split(',')) {
                const value = number(id);
                if (value !== null) census.add(value);
            }
            continue;
        }
        const sample = parseLine(line);
        if (sample === null) {
            if (!line.includes('FID|limit|') && !line.includes('FID|end|')) cut += 1;
            continue;
        }
        samples.push(sample);
    }
    return { samples, census, cut };
}

// ------------------------------------------------------------------ comparison

function expectedAt(track, t) {
    const samples = track.samples;
    if (samples.length === 0) return null;
    let low = 0;
    let high = samples.length - 1;
    while (low < high) {
        const middle = Math.ceil((low + high) / 2);
        if (samples[middle].t <= t) low = middle;
        else high = middle - 1;
    }
    const left = samples[low];
    const right = samples[low + 1] || left;
    const nearest = t < left.t ? left.t - t : Math.min(t - left.t, Math.abs(right.t - t));
    if (nearest > NEAR_MS) return null;
    const gap = right.t - left.t;
    const share = gap > 0 ? Math.max(0, Math.min(1, (t - left.t) / gap)) : 0;
    const pos = left.pos.map((value, axis) => value + (right.pos[axis] - value) * share);
    let eye = null;
    if (left.eye !== null) {
        const other = right.eye === null ? left.eye : right.eye;
        eye = left.eye.map((value, axis) => value + (other[axis] - value) * share);
    }
    return { pos, eye };
}

function distance(left, right) {
    const dx = left[0] - right[0];
    const dy = left[1] - right[1];
    const dz = left[2] - right[2];
    return Math.sqrt(dx * dx + dy * dy + dz * dz);
}

// The angle between two directions, in whole or fractional degrees. A zero
// vector has no direction and is reported as no measurement rather than as a
// difference of zero.
function angle(left, right) {
    const magnitude = (vector) => Math.sqrt(vector[0] * vector[0] + vector[1] * vector[1] + vector[2] * vector[2]);
    const a = magnitude(left);
    const b = magnitude(right);
    if (a === 0 || b === 0) return null;
    const dot = (left[0] * right[0] + left[1] * right[1] + left[2] * right[2]) / (a * b);
    return Math.acos(Math.max(-1, Math.min(1, dot))) * 180 / Math.PI;
}

function percentile(values, share) {
    if (values.length === 0) return null;
    const ordered = values.slice().sort((left, right) => left - right);
    const at = Math.min(ordered.length - 1, Math.max(0, Math.ceil(share * ordered.length) - 1));
    return ordered[at];
}

function mean(values) {
    if (values.length === 0) return null;
    return values.reduce((sum, value) => sum + value, 0) / values.length;
}

function same(left, right) {
    return left !== '' && right !== '' && left !== undefined && right !== undefined
        && left !== '-' && right !== '-' && left === right;
}

// A recorded expectation of '-' or an empty field is not a check: the recording
// stated nothing there, and counting it as a miss would understate the match.
function checked(want) {
    return want !== undefined && want !== '' && want !== '-';
}

function compare(recording, parsed) {
    const byActor = new Map();
    const seen = new Map();
    const errors = [];
    const eyeErrors = [];
    const lastTime = new Map();
    let covered = 0;
    let eyes = 0;

    for (const sample of parsed.samples) {
        const track = recording.actors.get(sample.id);
        seen.set(sample.id, (seen.get(sample.id) || 0) + 1);
        const row = byActor.get(sample.id) || {
            id: sample.id, class: '', name: '', samples: 0, compared: 0, eyes: 0,
            errors: [], eyeErrors: [], stance: [0, 0], anim: [0, 0], life: [0, 0], maxGap: 0,
        };
        row.samples += 1;
        if (track !== undefined) {
            row.class = track.class || row.class;
            row.name = track.name || row.name;
            const expected = expectedAt(track, sample.t);
            if (expected !== null) {
                const error = distance(sample.pos, expected.pos);
                row.errors.push(error);
                errors.push(error);
                row.compared += 1;
                covered += 1;
                if (expected.eye !== null && sample.eye !== null) {
                    const degrees = angle(sample.eye, expected.eye);
                    if (degrees !== null) {
                        row.eyeErrors.push(degrees);
                        eyeErrors.push(degrees);
                        row.eyes += 1;
                        eyes += 1;
                    }
                }
            }
        }
        const previous = lastTime.get(sample.id);
        if (previous !== undefined && sample.t > previous) {
            row.maxGap = Math.max(row.maxGap, sample.t - previous);
        }
        lastTime.set(sample.id, sample.t);
        for (const [field, want] of [['stance', sample.wantStance], ['anim', sample.wantAnim], ['life', sample.wantLife]]) {
            if (!checked(want)) continue;
            row[field][1] += 1;
            if (sample[field] === want) row[field][0] += 1;
        }
        byActor.set(sample.id, row);
    }

    const hits = (field) => [...byActor.values()].reduce((sum, row) => sum + row[field][0], 0);
    const checks = (field) => [...byActor.values()].reduce((sum, row) => sum + row[field][1], 0);
    const stanceHits = hits('stance');
    const stanceChecks = checks('stance');
    const animHits = hits('anim');
    const animChecks = checks('anim');
    const lifeHits = hits('life');
    const lifeChecks = checks('life');

    const recorded = [...recording.actors.keys()];
    // Every recorded actor that the report never names is a miss: the brief asks
    // for actors recorded but never seen, and an actor the viewer never created
    // was never played, so it is the largest miss of all. The census explains
    // which misses were never instantiated.
    const missing = recorded.filter(id => !seen.has(id));
    const instantiated = parsed.census;
    const absent = instantiated.size === 0 ? [] : recorded.filter(id => !instantiated.has(id));
    const extra = [...seen.keys()].filter(id => !recording.actors.has(id));
    const ids = [...byActor.keys()].sort((left, right) => left - right);
    const times = parsed.samples.map(sample => sample.t);
    const first = times.length === 0 ? null : Math.min(...times);
    const last = times.length === 0 ? null : Math.max(...times);
    const duration = recording.durationMs;

    return {
        file: recording.file,
        recordedActors: recorded.length,
        sampledActors: byActor.size,
        samples: parsed.samples.length,
        cut: parsed.cut,
        compared: covered,
        coverage: first === null ? null : {
            first,
            last,
            spanMs: last - first,
            durationMs: duration,
            share: duration === null || duration <= 0 ? null : Math.min(1, (last - first) / duration),
            beyondMs: duration === null ? 0 : Math.max(0, (last - first) - duration),
        },
        position: {
            mean: mean(errors),
            p95: percentile(errors, 0.95),
            max: errors.length === 0 ? null : Math.max(...errors),
        },
        eye: {
            samples: eyes,
            mean: mean(eyeErrors),
            p95: percentile(eyeErrors, 0.95),
            max: eyeErrors.length === 0 ? null : Math.max(...eyeErrors),
        },
        stance: { hits: stanceHits, checks: stanceChecks, share: stanceChecks === 0 ? null : stanceHits / stanceChecks },
        anim: { hits: animHits, checks: animChecks, share: animChecks === 0 ? null : animHits / animChecks },
        life: { hits: lifeHits, checks: lifeChecks, share: lifeChecks === 0 ? null : lifeHits / lifeChecks },
        missing,
        absent,
        extra,
        actors: ids.map(id => {
            const row = byActor.get(id);
            return {
                id,
                class: row.class,
                name: row.name,
                samples: row.samples,
                compared: row.compared,
                mean: mean(row.errors),
                p95: percentile(row.errors, 0.95),
                max: row.errors.length === 0 ? null : Math.max(...row.errors),
                eyeMean: mean(row.eyeErrors),
                eyeMax: row.eyeErrors.length === 0 ? null : Math.max(...row.eyeErrors),
                stance: row.stance[1] === 0 ? null : row.stance[0] / row.stance[1],
                anim: row.anim[1] === 0 ? null : row.anim[0] / row.anim[1],
                life: row.life[1] === 0 ? null : row.life[0] / row.life[1],
                maxGapMs: row.maxGap || 0,
            };
        }),
    };
}

// ----------------------------------------------------------------- presentation

function metres(value) {
    return value === null ? 'n/a' : value.toFixed(3);
}

function share(value) {
    return value === null ? 'n/a' : (value * 100).toFixed(1) + '%';
}

function degrees(value) {
    return value === null ? 'n/a' : value.toFixed(1) + ' deg';
}

// The engine turns a unit's head with lookAt or glanceAt, and both stop at about
// 60 degrees from the body forward for a 90 degree target. A sampled eye error at
// or past that cap is reported as a clamped gaze, because a clamp is a known
// engine limit and not a tracking failure. See docs and evidence for the
// measurement behind the number.
const HEAD_TURN_CAP_DEGREES = 60;

function capNote(summary) {
    if (summary.eye.max === null || summary.eye.max < HEAD_TURN_CAP_DEGREES) return null;
    return '  eye error reaches ' + degrees(summary.eye.max) + ', at or past the '
        + HEAD_TURN_CAP_DEGREES + ' degree head-turn cap: that sample is a clamped gaze, not a tracking failure';
}

function text(summary) {
    const lines = [];
    lines.push('  recording ' + summary.file + ', ' + summary.recordedActors
        + ' recorded actors, ' + summary.sampledActors + ' sampled, '
        + summary.samples + ' FID lines');
    if (summary.coverage !== null) {
        lines.push('  coverage  replay ' + (summary.coverage.first / 1000).toFixed(1) + ' s to '
            + (summary.coverage.last / 1000).toFixed(1) + ' s, ' + share(summary.coverage.share)
            + ' of ' + (summary.coverage.durationMs === null ? 'an unknown' : (summary.coverage.durationMs / 1000).toFixed(1)) + ' s'
            + (summary.coverage.beyondMs > 0
                ? '; replay time runs ' + (summary.coverage.beyondMs / 1000).toFixed(1) + ' s past the recording'
                : ''));
    } else {
        lines.push('  coverage  no FID line');
    }
    const matched = summary.compared === 0 ? 'no sample landed within ' + NEAR_MS + ' ms of a recorded sample'
        : share(summary.compared / summary.samples) + ' of the samples landed within ' + NEAR_MS + ' ms of a recorded sample';
    lines.push('  matched   ' + matched);
    lines.push('');
    const head = ['id', 'actor', 'samples', 'pos mean', 'pos p95', 'pos max', 'eye mean', 'eye max', 'stance', 'anim', 'life', 'gap'];
    const rows = summary.actors.map(actor => [
        String(actor.id),
        (actor.name || actor.class || '-').slice(0, 22),
        String(actor.samples),
        metres(actor.mean),
        metres(actor.p95),
        metres(actor.max),
        degrees(actor.eyeMean),
        degrees(actor.eyeMax),
        share(actor.stance),
        share(actor.anim),
        share(actor.life),
        actor.maxGapMs === 0 ? '-' : (actor.maxGapMs / 1000).toFixed(1) + ' s',
    ]);
    rows.push([
        'all',
        '',
        String(summary.samples),
        metres(summary.position.mean),
        metres(summary.position.p95),
        metres(summary.position.max),
        degrees(summary.eye.mean),
        degrees(summary.eye.max),
        share(summary.stance.share),
        share(summary.anim.share),
        share(summary.life.share),
        '',
    ]);
    const width = head.map((name, column) => Math.max(name.length, ...rows.map(row => row[column].length)));
    lines.push('  ' + head.map((name, column) => name.padEnd(width[column])).join('  ').trimEnd());
    for (const row of rows) {
        lines.push('  ' + row.map((value, column) => value.padEnd(width[column])).join('  ').trimEnd());
    }
    lines.push('');
    const note = capNote(summary);
    if (note !== null) lines.push(note);
    lines.push('  recorded but never seen  ' + (summary.missing.length === 0 ? 'none' : summary.missing.join(' ')));
    lines.push('  seen but never recorded  ' + (summary.extra.length === 0 ? 'none' : summary.extra.join(' ')));
    if (summary.absent !== undefined && summary.absent.length !== 0) {
        lines.push('  recorded, never instantiated (not played, so not a miss)  ' + summary.absent.join(' '));
    }
    if (summary.cut !== 0) lines.push('  unreadable FID lines     ' + summary.cut);
    return lines.join('\n');
}

function verdictRows(summary, limits) {
    const stated = Object.assign({}, LIMITS, limits || {});
    const rows = [];
    const add = (check, expected, measured, ok) => rows.push({ check, expected, measured, ok });
    add('fidelity position p95',
        'at most ' + stated.positionP95.toFixed(2) + ' m within ' + NEAR_MS + ' ms of a recorded sample',
        metres(summary.position.p95) + ' m over ' + summary.compared + ' samples',
        summary.position.p95 !== null && summary.position.p95 <= stated.positionP95);
    add('fidelity animation',
        'at least ' + share(stated.animation),
        share(summary.anim.share) + ' of ' + summary.anim.checks + ' samples',
        summary.anim.share !== null && summary.anim.share >= stated.animation);
    add('fidelity stance',
        'at least ' + share(stated.stance),
        share(summary.stance.share) + ' of ' + summary.stance.checks + ' samples',
        summary.stance.share !== null && summary.stance.share >= stated.stance);
    add('fidelity life state',
        'at least ' + share(stated.life),
        share(summary.life.share) + ' of ' + summary.life.checks + ' samples',
        summary.life.share !== null && summary.life.share >= stated.life);
    add('fidelity actors',
        'every recorded actor sampled, and no other',
        summary.missing.length + ' missing, ' + summary.extra.length + ' extra',
        summary.missing.length === 0 && summary.extra.length === 0);
    return rows;
}

// ---------------------------------------------------------------------- command

function parseArguments(argv) {
    const options = { recording: '', report: '', json: false, limits: {} };
    const rest = argv.slice(2);
    for (let index = 0; index < rest.length; index += 1) {
        const argument = rest[index];
        if (argument === '--json') options.json = true;
        else if (argument === '--ceiling') options.limits.positionP95 = Number(rest[index += 1]);
        else if (argument.startsWith('--ceiling=')) options.limits.positionP95 = Number(argument.split('=')[1]);
        else if (argument === '--floor') options.limits.animation = Number(rest[index += 1]);
        else if (argument.startsWith('--floor=')) options.limits.animation = Number(argument.split('=')[1]);
        else if (argument.startsWith('--')) throw bad('unknown option `' + argument + '`');
        else if (options.recording === '') options.recording = argument;
        else if (options.report === '') options.report = argument;
        else throw bad('two inputs only, and `' + argument + '` is a third');
    }
    if (options.recording === '' || options.report === '') {
        throw bad('state a recording and a report: node validation/fidelity-diff.cjs <replay.pbo> <report.rpt>');
    }
    for (const key of Object.keys(options.limits)) {
        if (!Number.isFinite(options.limits[key])) throw bad('a stated limit is not a number: ' + key);
    }
    return options;
}

function run(options) {
    if (!fs.existsSync(options.recording)) throw bad('no file at ' + path.resolve(options.recording));
    if (!fs.existsSync(options.report)) throw bad('no file at ' + path.resolve(options.report));
    const recording = readRecording(options.recording);
    const parsed = parseFidLines(fs.readFileSync(options.report, 'utf8'));
    const summary = compare(recording, parsed);
    const rows = verdictRows(summary, options.limits);
    const pass = rows.every(row => row.ok);
    return { summary, rows, pass, text: text(summary) };
}

function main(argv) {
    let options;
    try {
        options = parseArguments(argv);
        const result = run(options);
        if (options.json) console.log(JSON.stringify(result.summary, null, 2));
        else {
            console.log(result.text);
            console.log('');
            for (const row of result.rows) {
                console.log('  ' + (row.ok ? 'ok   ' : 'FAIL ') + row.check + ': ' + row.expected + ', measured ' + row.measured);
            }
        }
        return result.pass ? 0 : 4;
    } catch (error) {
        console.error('fidelity-diff: ' + error.message);
        return 2;
    }
}

if (require.main === module) {
    process.exitCode = main(process.argv);
}

module.exports = {
    readRecording, parseLine, parseFidLines, compare, verdictRows, text, mergeRun, durationOf,
    LIMITS, MARKER, REPO,
};
