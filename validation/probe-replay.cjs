'use strict';
// Unattended replay probe: one client launch, one replay played to its own
// end, one verdict read from the report the replay wrote.
//
// Usage: node validation/probe-replay.cjs <replay.pbo> [--keep] [--sound]
//        [--seek <ms>] [--timeout <s>] [--set NAME=VALUE]...
//
// Exit 0 pass, 2 an input the run cannot read, 3 a prerequisite the run names,
// 4 a probe that failed.
//
// `--seek` starts the window under test at a stated timecode: the replay is
// still loaded from its first frame, then seeked once, and everything the
// verdict weighs is measured from that timecode. A run that seeks costs the
// seek plus its window, not the whole recording, and the verdict states the
// timecode and the generation it was opened on so a superseded seek cannot
// pass as a clean one.
//
// The mission this run plays is a copy of the input that differs in one
// member: `init.sqf` gains `BRP_probe = true;` and one line per `--set`, so a
// run can turn a runtime gate off without a code change. The runtime compiles
// `replay\probe.sqf` only when the mission variable is true, and it defaults to
// false, so a normal replay never sees the probe. Nothing else in
// the copy is touched, and no recording, conversion or playback path changes.
//
// The copy is packed with the repository's own PBO writer, so the run writes
// no mission by hand and needs no input from a person.

const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawn, spawnSync } = require('node:child_process');
const { openPbo, unpack, member, savePbo } = require('../producer/portable/lib/pbo-runtime.cjs');
const { revision: manifestRevision } = require('../producer/portable/lib/replay-manifest.cjs');

const STEAM_APP = '107410';
const GAME_NAME = 'Arma 3';
const BINARY = 'arma3_x64.exe';
// The dedicated server is a separate native install on this host, so a run
// that does not need a display needs no Proton, no prefix and no lock.
const SERVER_BINARY = 'arma3server_x64';
const SERVER_DIR = process.env.BRP_SERVER
    || '/ext/SteamLibrary/steamapps/common/Arma 3 Server';
// The client only. A dedicated server does not hold the display, so it is
// never refused for and never stopped by this run.
const STEAM_GAME = ['arma3_x64.exe', 'arma3_x64'];
const PREFIX = process.env.BRP_PREFIX || '/ext/SteamLibrary/steamapps/compatdata/' + STEAM_APP + '/pfx';
const GAME_DIR = process.env.BRP_GAME || '/ext/SteamLibrary/steamapps/common/' + GAME_NAME;
const PROTON = process.env.BRP_PROTON
    || path.join(os.homedir(), '.steam/steam/compatibilitytools.d/Proton-CachyOS Latest/proton');
const STEAM_ROOT = process.env.STEAM_ROOT || path.join(os.homedir(), '.steam/steam');
const MOD_DIR = process.env.BRP_MOD || '';
// The window the client runs in. A visual check must run at the display's own
// resolution, because the HUD is sized in safe-zone units and a small window
// makes every size look wrong for the wrong reason.
let WINDOW = { x: 0, y: 0, width: 1280, height: 720 };
const REPO = path.join(__dirname, '..');

// The frame gap the run holds itself to. Measured on this machine during the
// 88 s vanilla Altis replay: the typical gap is 20 to 22 ms and the worst in
// steady playback is 135 ms. A frame at 60 fps is 16.7 ms. The ceiling sits
// above the measured worst and far below the six second stall a window capture
// causes, so a healthy replay passes and a stalled one fails.
const FRAME_CEILING_MS = 250;
// A dedicated server runs no render loop, so the client's frame ceiling does
// not describe it. Its ceiling is measured on this machine across headless
// runs: 133 to 429 ms under the load of other sessions, on a replay short
// enough that the first chunk load sits inside the measured window. 500 ms is
// above every run that reached its end and far below a stalled one.
const HEADLESS_CEILING_MS = 500;
// The drift case weighs the wind a replay applies against the vector an
// injected script forces. The engine ramps toward whatever is set: measured on
// this machine, the reading moved 1.0 to 1.3 m/s in one second after a forced
// vector, so the floor is above that ramp and a nudge cannot be counted as a
// replacement. The hold is the runtime's own reassert tolerance.
const DRIFT_FLOOR = 1.5;
const DRIFT_HOLD = 0.5;
const DRIFT_WINDOW = 6;
// The replay clock must advance this share of the wall time between the ready
// mark and the end mark, so a run that idles mid-replay is not a pass.
const CLOCK_SHARE = 0.95;
const MARKER = 'DRPROBE|';
// The least window a run can weigh: a mark at 1 s and one at 5 s, so a seek
// that leaves less than a second is refused instead of measured.
const SEEK_MINIMUM = 1000;
// The marks the run captures the client window at, when `--capture` is stated.
// A capture stalls this client's frame by about six seconds, so it is off by
// default and taken after the first second, never on the ready mark.
const CAPTURE_MARKS = ['t5', 't40'];
// The harness bound is derived from the window under test, because a bound
// shorter than the window cannot produce a verdict about it. The probe mode's
// own limits are the floor: it allows LOAD_ALLOWANCE to reach the first frame
// and ends a run that outlives its own length by RUN_SLACK.
//
// Both values are provisional and must be replaced by a measurement. The worst
// observed mission-internal load is 106235 ms: the DRPROBE|ready mark of one
// recorded run, which is the time from the probe compiling to the replay's
// first frame and excludes the client's own boot. No run has yet measured the
// whole launch to that mark, so the 240 s here keeps the headroom that boot
// needs. Every run now prints `load`, the time from launch to the ready mark,
// and the value here is set from the worst of three such lines.
const LOAD_ALLOWANCE = 240;
const RUN_SLACK = 120;
const DEFAULT_TIMEOUT = 480;

function sleep(ms) {
    Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, ms);
}

function windows(file) {
    return 'Z:' + '\\' + path.resolve(file).replace(/^\/+/, '').split('/').join('\\');
}

function presence(name, file) {
    if (!fs.existsSync(file)) {
        throw new Missing(name + ' is absent: ' + file);
    }
    return file;
}

class Missing extends Error {}

class Absent extends Error {}

// ---------------------------------------------------------------- the markers

// A report quotes the string a mission logs, and may number the line first, so
// the marker is the run that starts with the prefix and not the whole line.
function bodyOf(line) {
    const at = line.indexOf(MARKER);
    if (at < 0) return null;
    return line.slice(at).replace(/["\s]+$/, '');
}

function number(text) {
    const value = Number(text);
    return Number.isFinite(value) ? value : null;
}

// One pass over the report. A marker that does not parse is counted in `cut`
// and never thrown, because a report cuts a long line and a reader must see it.
function parseLines(entries) {
    const record = {
        version: 1,
        limit: null,
        ready: null,
        seek: null,
        seeked: null,
        forced: null,
        released: null,
        display: null,
        steps: [],
        end: null,
        safety: null,
        stopping: null,
        fallbacks: [],
        focus: [],
        jumps: [],
        state: null,
        warm: null,
        unwarmed: [],
        cut: [],
        marks: 0
    };
    for (const entry of entries) {
        const text = String(entry.text === undefined ? '' : entry.text);
        const at = Number(entry.at === undefined ? 0 : entry.at);
        if (text.includes('DREWSKI_FALLBACK')) record.fallbacks.push(text.trim());
        if (text.includes('DREWSKI_WARMUP|')) {
            const body = text.slice(text.indexOf('DREWSKI_WARMUP|') + 'DREWSKI_WARMUP|'.length)
                .replace(/["\s]+$/, '');
            const fields = {};
            for (const part of body.split('|')) {
                const at = part.indexOf('=');
                if (at > 0) fields[part.slice(0, at).trim()] = part.slice(at + 1).trim();
            }
            record.warm = fields;
        }
        if (text.includes('DREWSKI_WARMUP_UNWARMED|')) {
            record.unwarmed.push(text.trim());
        }
        const body = bodyOf(text);
        if (body === null) continue;
        const fields = body.split('|');
        if (fields[0] !== 'DRPROBE') continue;
        const kind = fields[1];
        let mark = null;
        if (kind === 'limit' && fields.length >= 5) {
            const load = number(fields[2]);
            const stall = number(fields[3]);
            const slack = number(fields[4]);
            if (load !== null && stall !== null && slack !== null) {
                mark = { load, stall, slack };
                record.limit = Object.assign({ at }, mark);
            }
        } else if (kind === 'ready' && fields.length >= 6) {
            const wallMs = number(fields[2]);
            const durationMs = number(fields[3]);
            const actors = number(fields[4]);
            const entities = number(fields[5]);
            if (wallMs !== null && durationMs !== null && actors !== null && entities !== null) {
                mark = { wallMs, durationMs, actors, entities };
                record.ready = Object.assign({ at }, mark);
            }
        } else if (kind === 'seek' && fields.length >= 5 && fields[4] === 'back') {
            // A backward jump the probe observed and weighed as a seek. The
            // stated seek a run asks for is the same tag with two fields, so the
            // third field tells them apart.
            const from = number(fields[2]);
            const to = number(fields[3]);
            if (from !== null && to !== null) {
                mark = { from, to };
                record.jumps.push(Object.assign({ at }, mark));
            }
        } else if (kind === 'seek' && fields.length >= 4) {
            const requested = number(fields[2]);
            const generation = number(fields[3]);
            if (requested !== null && generation !== null) {
                mark = { requested, generation };
                record.seek = Object.assign({ at }, mark);
            }
        } else if (kind === 'seeked' && fields.length >= 4) {
            const replayMs = number(fields[2]);
            const generation = number(fields[3]);
            if (replayMs !== null && generation !== null) {
                mark = { replayMs, generation };
                record.seeked = Object.assign({ at }, mark);
            }
        } else if (kind === 'display' && fields.length >= 4) {
            const missing = number(fields[2]);
            const idd = number(fields[3]);
            if (missing !== null && idd !== null) {
                mark = { missing, idd };
                record.display = Object.assign({ at }, mark);
            }
        } else if ((kind === 'forced' || kind === 'released') && fields.length >= 4) {
            const replayMs = number(fields[2]);
            const wallMs = number(fields[3]);
            if (replayMs !== null && wallMs !== null) {
                mark = { replayMs, wallMs };
                if (kind === 'forced') record.forced = Object.assign({ at }, mark);
                else record.released = Object.assign({ at }, mark);
            }
        } else if (kind === 'step' && fields.length >= 6) {
            const replayMs = number(fields[3]);
            const fps = number(fields[4]);
            const gapMs = number(fields[5]);
            if (replayMs !== null && fps !== null && gapMs !== null && fields[2] !== '') {
                mark = { name: fields[2], replayMs, fps, gapMs };
                record.steps.push(Object.assign({ at }, mark));
            }
        } else if (kind === 'end' && fields.length >= 4) {
            const replayMs = number(fields[2]);
            if (replayMs !== null) {
                // The runtime's generation at the end and the one the window was
                // opened on are stated when the run reports them, so a seek a
                // later request superseded during the window is visible.
                const generation = fields.length >= 6 ? number(fields[4]) : null;
                const window = fields.length >= 6 ? number(fields[5]) : null;
                mark = { replayMs, reason: fields[3], generation, window };
                record.end = Object.assign({ at }, mark);
            }
        } else if (kind === 'focus' && fields.length >= 4) {
            const focused = number(fields[2]);
            const replayMs = number(fields[3]);
            if (focused !== null && replayMs !== null) {
                mark = { focused, replayMs };
                record.focus.push(Object.assign({ at }, mark));
            }
        } else if (kind === 'state' && fields.length >= 3) {
            const state = {};
            for (const part of fields.slice(2)) {
                const eq = part.indexOf('=');
                if (eq > 0) state[part.slice(0, eq)] = part.slice(eq + 1);
            }
            if (Object.keys(state).length !== 0) {
                mark = state;
                record.state = Object.assign({ at }, state);
            }
        } else if (kind === 'safety' && fields.length >= 4) {
            const replayMs = number(fields[3]);
            if (replayMs !== null) {
                mark = { reason: fields[2], replayMs };
                record.safety = Object.assign({ at }, mark);
            }
        } else if (kind === 'stopping' && fields.length >= 4) {
            const replayMs = number(fields[3]);
            if (replayMs !== null) {
                mark = { reason: fields[2], replayMs };
                record.stopping = Object.assign({ at }, mark);
            }
        }
        if (mark === null) {
            record.cut.push(text.trim().slice(0, 80));
        } else {
            record.marks += 1;
        }
    }
    return record;
}

function parseText(text, at) {
    const stamp = at === undefined ? 0 : at;
    return parseLines(text.split(/\r?\n/).map(line => ({ text: line, at: stamp })));
}

// The lines a forced display leaves, read from the report as the runtime wrote
// them. `playback held` is not a DRPROBE mark: it is the runtime's own line, and
// its seconds and the condition it names are what the wedge row weighs.
function wedgeFacts(text) {
    const held = [];
    const timing = [];
    for (const line of String(text).split(/\r?\n/)) {
        const h = line.match(/playback held (\d+) s by the ([^,"]+), resumed/);
        if (h !== null) held.push({ seconds: Number(h[1]), by: h[2] });
        const t = line.match(/Drewski Replay Mod timing t=(\d+)/);
        if (t !== null) timing.push(Number(t[1]));
    }
    return { held, timing };
}

// One pass over a whole report. The report numbers each line with its own
// clock, so the wall time of a mark comes from the log rather than from the
// moment a reader saw it. A clock that runs past midnight rolls over once.
function parseReport(text) {
    const entries = [];
    let previous = -1;
    let day = 0;
    for (const line of text.split(/\r?\n/)) {
        const clock = line.match(/^\s*(\d+):(\d\d):(\d\d)\s/);
        let at = previous;
        if (clock) {
            const seconds = Number(clock[1]) * 3600 + Number(clock[2]) * 60 + Number(clock[3]);
            let value = day * 86400 + seconds;
            if (previous >= 0 && value + 43200 < previous) {
                day += 1;
                value += 86400;
            }
            if (value >= previous) previous = value;
            at = value * 1000;
        }
        entries.push({ text: line, at: at < 0 ? 0 : at });
    }
    return parseLines(entries);
}

// The first second of playback pays a one-off cost: the engine loads the mod's
// move type and the mission's animation payload, measured at about six seconds
// here. That work happens once per run and in every run, so the frame gap and
// the clock are weighed from the 1 s mark, and the excluded window is stated.
function steady(record) {
    return record.steps.filter(step => step.name !== 't1');
}

function maxGap(record) {
    const steps = steady(record);
    if (steps.length === 0) return null;
    return steps.reduce((high, step) => Math.max(high, step.gapMs), 0);
}

// A run that forced a display states its frame gaps in two parts. The frames
// inside the forced window are Arma building its own menu, which a player pays
// too when they open the pause menu, so they are weighed as menu construction
// and not as playback. They are still counted and their worst is still stated:
// a cost the operator can feel must not vanish from the row. A frame outside the
// window is weighed against the same ceiling as before.
function gapSplit(record) {
    const forced = record.forced;
    const released = record.released;
    const inside = { count: 0, max: 0 };
    let outside = null;
    for (const step of steady(record)) {
        if (forced !== null && released !== null
            && step.replayMs >= forced.replayMs && step.replayMs <= released.replayMs) {
            inside.count += 1;
            inside.max = Math.max(inside.max, step.gapMs);
            continue;
        }
        outside = outside === null ? step.gapMs : Math.max(outside, step.gapMs);
    }
    return { outside, inside };
}

// The replay clock against the wall time it was read at, from the 1 s mark of
// the window to its end. A run that started at a timecode begins that window
// at the timecode, which shifts both readings by the same amount, so the share
// is unchanged. The offset is stated in the row so it reads the same way at
// 0 ms and at 200000 ms.
function clockOf(record) {
    const start = record.steps.find(step => step.name === 't1');
    if (start === undefined || record.end === null) return null;
    const elapsed = record.end.at - start.at;
    if (elapsed <= 0) return null;
    const advanced = record.end.replayMs - start.replayMs;
    const offset = record.seeked === null ? 0 : record.seeked.replayMs;
    return { elapsed, advanced, share: advanced / elapsed, offset, start: start.replayMs };
}

// A stated seek, the generation the window was opened on, and the generation
// the runtime ended on. A run that seeks must say so, and a seek that a later
// request superseded must never read as the window it was asked for.
function seekOk(record, options) {
    const asked = options === undefined || options.seek === undefined ? null : options.seek;
    if (asked === null) return record.seek === null && record.seeked === null;
    if (record.seek === null || record.seeked === null) return false;
    if (record.seek.requested !== asked) return false;
    if (record.seeked.generation !== record.seek.generation) return false;
    const end = record.end;
    if (end !== null && end.generation !== null && end.window !== null && end.generation !== end.window) {
        return false;
    }
    const first = record.steps.length === 0 ? null : record.steps[0];
    return first === null || record.seeked.at < first.at;
}

function seekExpected(options) {
    const asked = options === undefined || options.seek === undefined ? null : options.seek;
    if (asked === null) return 'no seek: the run starts at 0 ms';
    return 'the window starts at ' + asked + ' ms and the generation holds to the end';
}

function seekMeasured(record, options) {
    const asked = options === undefined || options.seek === undefined ? null : options.seek;
    if (asked === null) {
        return record.seek === null
            ? 'started at 0 ms'
            : 'UNSTATED SEEK to ' + record.seek.requested + ' ms';
    }
    if (record.seek === null) return 'no seek mark: the window did not start at ' + asked + ' ms';
    if (record.seeked === null) {
        return 'searched for ' + record.seek.requested + ' ms and never landed';
    }
    if (record.seek.requested !== asked) {
        return 'seeked to ' + record.seek.requested + ' ms, not ' + asked + ' ms';
    }
    if (record.seeked.generation !== record.seek.generation) {
        return 'SUPERSEDED: asked on generation ' + record.seek.generation
            + ', landed on ' + record.seeked.generation;
    }
    const end = record.end;
    if (end !== null && end.generation !== null && end.window !== null && end.generation !== end.window) {
        return 'SUPERSEDED IN THE WINDOW: opened on generation ' + end.window
            + ', ended on ' + end.generation;
    }
    const first = record.steps.length === 0 ? null : record.steps[0];
    if (first !== null && record.seeked.at >= first.at) {
        return 'the first mark preceded the seek: the window was not measured';
    }
    return 'started at ' + Math.round(record.seeked.replayMs) + ' ms, generation '
        + record.seeked.generation
        + (end === null || end.generation === null ? '' : ' to ' + end.generation);
}

// A drift fixture states two things in the report: each forced vector, and the
// engine's wind reading once a second. Both are read here so the case can be
// weighed over a window instead of at one instant.
const DRIFT_INJECT = /TASK77\|inject\|[^|]*\|s=(\d+)/;
const DRIFT_WIND = /TASK77\|wind\|s=(\d+)\|\[([^\]]+)\]/;

function driftReadings(text) {
    let injected = null;
    let injectedAt = null;
    const samples = [];
    for (const line of String(text).split(/\r?\n/)) {
        const inject = DRIFT_INJECT.exec(line);
        if (inject !== null && injectedAt === null) {
            injectedAt = Number(inject[1]);
            const forced = /setWind\s*\[\s*([-0-9.]+)\s*,\s*([-0-9.]+)/.exec(line);
            injected = forced === null ? [0, 0] : [Number(forced[1]), Number(forced[2])];
            continue;
        }
        const wind = DRIFT_WIND.exec(line);
        if (wind === null) continue;
        const parts = wind[2].split(',').map(Number);
        if (parts.length < 2 || parts.some(value => !Number.isFinite(value))) continue;
        samples.push({ second: Number(wind[1]), x: parts[0], y: parts[1] });
    }
    return { injected, injectedAt, samples };
}

// The window after the first injection, weighed as a whole: the largest
// difference says the replacement was seen, and the reading at the end says the
// recorded vector was put back. One instant cannot say both.
function driftJudgement(text, options) {
    const settings = options || {};
    const target = settings.drift;
    const window = settings.driftWindow || DRIFT_WINDOW;
    const floor = settings.driftFloor || DRIFT_FLOOR;
    const hold = settings.driftHold || DRIFT_HOLD;
    const read = driftReadings(text);
    const line = /DREWSKI_ENV\|drift=wind\|/.test(String(text));
    // A silent watchdog cannot be told from a working one unless the row states
    // how many corrections it wrote: a run with none reads "0 corrections".
    const corrections = String(text).split(/\r?\n/)
        .filter(entry => /DREWSKI_ENV\|drift=/.test(entry)).length;
    const stated = corrections + ' correction' + (corrections === 1 ? '' : 's');
    if (target === undefined || target === null) {
        return { ok: false, measured: 'no recorded vector was stated to weigh against, DREWSKI_ENV|drift '
            + (line ? 'present' : 'absent'), line, window, floor, hold };
    }
    if (read.injectedAt === null) {
        return { ok: false, measured: 'no injection line in the report, DREWSKI_ENV|drift '
            + (line ? 'present' : 'absent'), line, window, floor, hold };
    }
    const inside = read.samples.filter(sample => sample.second >= read.injectedAt
        && sample.second < read.injectedAt + window);
    if (inside.length < 2) {
        return { ok: false, measured: 'fewer than two readings inside the ' + window + ' s window, DREWSKI_ENV|drift '
            + (line ? 'present' : 'absent'), line, window, floor, hold };
    }
    let worst = -1;
    let worstSecond = null;
    for (const sample of inside) {
        const shift = Math.hypot(sample.x - target[0], sample.y - target[1]);
        if (shift > worst) {
            worst = shift;
            worstSecond = sample.second;
        }
    }
    const end = inside[inside.length - 1];
    const endShift = Math.hypot(end.x - target[0], end.y - target[1]);
    const ok = worst >= floor && endShift <= hold;
    const round = (value) => Math.round(value * 100) / 100;
    return {
        ok,
        worst: round(worst),
        worstSecond,
        end: round(endShift),
        readings: inside.length,
        window,
        floor,
        hold,
        line,
        corrections,
        measured: 'worst ' + round(worst) + ' m/s at s=' + worstSecond + ', end ' + round(endShift)
            + ' m/s over ' + inside.length + ' readings in ' + window + ' s (floor ' + floor
            + ', hold ' + hold + '), ' + stated
            + ', DREWSKI_ENV|drift ' + (line ? 'present' : 'absent')
    };
}

// The verdict, as a table of rows. A row that misses makes the probe fail, and
// the exit code is the code the run returns.
function judge(record, options) {
    const ceiling = (options && options.ceiling) || FRAME_CEILING_MS;
    const gapName = (options && options.gapName) || 'frame gap';
    const share = (options && options.share) || CLOCK_SHARE;
    const rows = [];
    const add = (check, expected, measured, ok) => rows.push({ check, expected, measured, ok });

    add('replay start',
        'a DRPROBE|ready line',
        record.ready === null
            ? 'absent'
            : record.ready.actors + ' actors, ' + record.ready.entities + ' entities, '
                + Math.round(record.ready.durationMs / 1000) + ' s',
        record.ready !== null);

    add('seek', seekExpected(options), seekMeasured(record, options), seekOk(record, options));

    // The runtime row is a statement, not a gate: a shipped file or a kept
    // archive is always reported, so a run can never ship one in silence.
    add('runtime',
        'the policy stated, and what it did',
        (options && options.runtime) || 'no policy stated',
        true);

    const warm = record.warm;
    const warmOk = warm !== null
        && warm.classes !== undefined
        && (warm.budget === undefined || record.unwarmed.length > 0);
    add('warm-up',
        'a DREWSKI_WARMUP|classes= line, and no budget=hit without DREWSKI_WARMUP_UNWARMED',
        warm === null
            ? 'absent'
            : warm.skipped === 'true'
                ? 'skipped=true'
                : 'classes=' + warm.classes + ' anims=' + warm.anims + ' sounds=' + warm.sounds
                    + ' particles=' + warm.particles
                    + (warm.budget === 'hit'
                        ? ' budget=hit, ' + record.unwarmed.length + ' unwarmed lines'
                        : ''),
        warmOk);

    const names = record.steps.map(step => step.name);
    add('marks',
        'a mark at 1 s, 5 s, then every 5 s',
        names.length === 0 ? 'none' : names.join(' '),
        names.includes('t1') && names.includes('t5'));

    add('replay end',
        'a DRPROBE|end line',
        record.end === null ? 'absent' : record.end.replayMs + ' ms, ' + record.end.reason,
        record.end !== null);

    // A play run weighs the recording as a playback proof: the marks advance
    // in order and the end lands on the duration the manifest states.
    if (options && options.play) {
        const ordered = record.steps.every((step, index) => index === 0
            || step.replayMs >= record.steps[index - 1].replayMs);
        const stated = Number.isFinite(options.duration) ? options.duration : null;
        add('playback',
            'marks in order, and an end at the replay\'s stated duration',
            (record.steps.length === 0 ? 'no marks' : record.steps.length + ' marks'
                + (ordered ? ' in order' : ' out of order'))
                + (record.end === null ? ', no end' : ', end ' + record.end.replayMs + ' ms of '
                    + (stated === null ? 'an unstated duration' : stated + ' ms')),
            record.ready !== null && record.steps.length !== 0 && ordered
                && record.end !== null && stated !== null && record.end.replayMs === stated);
    }

    add('safety',
        'absent',
        record.safety === null ? 'absent' : record.safety.reason + ' at ' + record.safety.replayMs + ' ms',
        record.safety === null);

    // A backward jump is a seek. The probe weighs it as one and never reports it
    // as a stall, so a stall that follows a jump inside the stall window is the
    // fault this rule exists to keep out: the clock moved, so nothing was stuck.
    const limit = record.limit === null ? 15 : record.limit.stall;
    const afterJump = record.jumps.filter(jump => record.safety !== null
        && record.safety.reason === 'stall'
        && record.safety.replayMs >= jump.to
        && record.safety.replayMs - jump.to <= (limit + 1) * 1000);
    add('backward seek',
        'a jump back is a seek, and no stall follows one',
        record.jumps.length === 0
            ? 'no backward jump'
            : record.jumps.length + ' jump(s), ' + afterJump.length + ' followed by a stall'
                + (afterJump.length === 0 ? '' : ' at ' + afterJump[0].to + ' -> ' + record.safety.replayMs),
        afterJump.length === 0);

    const control = record.safety !== null && record.safety.reason === 'control';
    const lost = record.focus.filter(mark => mark.focused === 0).length;
    add('control',
        'the client kept focus, or regained it',
        control
            ? 'CONTROL FAILURE: no focus from ' + (record.focus.length === 0 ? 'the start' : 'a focus loss')
                + ' until the run ended at ' + record.safety.replayMs + ' ms'
            : lost === 0
                ? 'held for the whole run'
                : lost + ' focus loss(es), regained, so the frozen time was not weighed',
        !control);

    const split = gapSplit(record);
    const forcedHeld = record.forced !== null && record.released !== null;
    const gap = forcedHeld ? split.outside : maxGap(record);
    add(gapName,
        'at most ' + ceiling + ' ms after the first second'
            + (forcedHeld ? ', outside the forced window' : ''),
        (forcedHeld && gap === null ? 'no frame outside the forced window' : gap === null ? 'no mark' : gap + ' ms')
            + (options === undefined || options.load === undefined ? ''
                : ', ready ' + (options.load.readyMs === null ? 'never'
                    : (options.load.readyMs / 1000).toFixed(1) + ' s after launch')
                    + ', ' + options.load.others + ' other Arma process(es) at launch'),
        forcedHeld ? (gap === null || gap <= ceiling) : (gap !== null && gap <= ceiling));

    const allow = options !== undefined && options.fallback === 'allow';
    const missing = fallbackClasses(record);
    add('fallback',
        allow ? 'missing content allowed: reported, not failed' : 'no DREWSKI_FALLBACK line',
        record.fallbacks.length === 0
            ? '0'
            : record.fallbacks.length + (missing.length === 0
                ? ''
                : ' (' + missing.slice(0, 3).join(', ') + (missing.length > 3 ? ', ...' : '') + ')'),
        allow || record.fallbacks.length === 0);

    const clock = clockOf(record);
    add('clock',
        'at least ' + Math.round(share * 100) + ' percent of the wall time after the 1 s mark'
            + (clock === null || clock.offset === 0 ? '' : ' of the window at ' + Math.round(clock.offset) + ' ms'),
        clock === null
            ? 'no 1 s mark and end pair'
            : Math.round(clock.advanced) + ' ms of ' + Math.round(clock.elapsed) + ' ms, '
                + (clock.share * 100).toFixed(1) + ' percent'
                + (clock.offset === 0 ? '' : ' from ' + Math.round(clock.start) + ' ms'),
        clock !== null && clock.share >= share);

    if (options && options.driftResult !== undefined) {
        const drift = options.driftResult;
        add('drift',
            'the reading inside ' + drift.window + ' s of the injection moves by at least ' + drift.floor
                + ' m/s and is back within ' + drift.hold + ' m/s at the end',
            drift.measured,
            drift.ok);
    }

    add('log integrity',
        'no cut or unreadable marker',
        String(record.cut.length),
        record.cut.length === 0);

    // A forced display turns the hold into a designed event, so the run judges
    // it. The replay clock is read at the moment the display opened and at the
    // moment the probe released it: a clock that moved while the display was
    // still open can only have resumed through the runtime's own bound, and the
    // line the runtime writes is what proves it came from there. A clock that
    // did not move is the hold that never releases, which is the fault.
    let wedgeCode = 0;
    if (options !== undefined && options.openDisplay !== null && options.openDisplay !== undefined) {
        const facts = options.wedge || { held: [], timing: [] };
        const forced = record.forced;
        const released = record.released;
        const held = facts.held.filter(line => line.by === 'interrupt display');
        const moved = forced !== null && released !== null ? released.replayMs - forced.replayMs : null;
        const resumed = forced === null ? 0 : facts.timing.filter(ms => ms > forced.replayMs).length;
        const failures = [];
        const wrongDisplay = record.display === null || record.display.missing !== 0 || record.display.idd !== 49;
        if (forced === null || released === null) failures.push(5);
        if (wrongDisplay) failures.push(9);
        if (moved !== null && moved <= 0) failures.push(6);
        if (held.length !== 1) failures.push(7);
        if (forced !== null && resumed === 0) failures.push(8);
        wedgeCode = failures.length === 0 ? 0 : Math.min(...failures);
        add('wedge',
            'the clock moves again with one held line naming the interrupt display',
            forced === null
                ? 'no DRPROBE|forced and released pair'
                : 'forced ' + forced.replayMs + ' ms, released '
                    + (released === null ? 'absent' : released.replayMs + ' ms, the clock moved ' + moved + ' ms')
                    + ', ' + held.length + ' held line(s), ' + resumed + ' timing line(s) after it'
                    + (record.display === null ? ', no display mark' : ', display idd ' + record.display.idd)
                    + ', ' + split.inside.count + ' frame(s) inside the window'
                    + (split.inside.count === 0 ? '' : ', max ' + split.inside.max + ' ms, weighed as menu construction, not playback'),
            wedgeCode === 0);
    }

    const pass = rows.every(row => row.ok);
    return { rows, pass, code: pass ? 0 : (wedgeCode === 0 ? 4 : wedgeCode) };
}

// The least a run can take: the window under test at its own rate, the time the
// probe mode allows to reach the first frame, and the slack it allows past the
// end. A seek shortens the window and therefore the bound, never the reverse.
function boundFor(durationMs, seekMs) {
    if (!Number.isFinite(durationMs) || durationMs <= 0) return DEFAULT_TIMEOUT;
    const seek = Number.isFinite(seekMs) && seekMs > 0 ? seekMs : 0;
    const window = Math.max(0, durationMs - seek);
    return Math.ceil(window / 1000) + LOAD_ALLOWANCE + RUN_SLACK;
}

function fallbackClasses(record) {
    const names = [];
    for (const line of record.fallbacks) {
        const found = line.match(/class=([^|"\s]+)/);
        if (found !== null && !names.includes(found[1])) names.push(found[1]);
    }
    return names;
}

function table(result) {
    const lines = [];
    const width = (key) => Math.max(key.length, ...result.rows.map(row => row[key].length));
    const check = width('check');
    const expected = width('expected');
    lines.push('  ' + 'check'.padEnd(check) + '  ' + 'expected'.padEnd(expected) + '  ' + 'measured  result');
    for (const row of result.rows) {
        lines.push('  ' + row.check.padEnd(check) + '  ' + row.expected.padEnd(expected) + '  '
            + row.measured + '  ' + (row.ok ? 'ok' : 'FAIL'));
    }
    lines.push('  ' + 'verdict'.padEnd(check) + '  ' + (result.pass ? 'pass' : 'fail'));
    return lines.join('\n');
}

// ------------------------------------------------------------- prerequisites

// A client process, by the name the kernel states for its image and by the
// name the command line states, because Proton launches the game inside a
// runtime whose own image is the runtime and not the game. This process is
// skipped, so the names in its own arguments never match it.
function clientRunning() {
    const found = [];
    for (const entry of fs.readdirSync('/proc')) {
        if (!/^\d+$/.test(entry)) continue;
        const pid = Number(entry);
        if (pid === process.pid) continue;
        let image;
        let command;
        try {
            image = fs.readlinkSync('/proc/' + entry + '/exe');
            command = fs.readFileSync('/proc/' + entry + '/cmdline', 'latin1').split('\u0000')[0];
        } catch {
            continue;
        }
        const named = [path.basename(image.toLowerCase()),
            path.basename(command.split('\\').join('/').toLowerCase())];
        for (const name of STEAM_GAME) {
            if (named.includes(name.toLowerCase())) found.push(pid + ' ' + name);
        }
    }
    return found;
}

// Every Arma process the kernel states by image, so a run can say what else
// held the machine when it started: a frame gap is the replay's or the host's,
// and the count is what tells them apart.
function armaProcesses() {
    const found = [];
    for (const entry of fs.readdirSync('/proc')) {
        if (!/^\d+$/.test(entry)) continue;
        let image;
        try {
            image = fs.readlinkSync('/proc/' + entry + '/exe');
        } catch {
            continue;
        }
        const name = path.basename(image).toLowerCase();
        if (/^arma3(server)?(_x64)?(\.exe)?$/.test(name)) found.push(name);
    }
    return found;
}

function steamRunning() {
    return spawnSync('pgrep', ['-x', 'steam'], { encoding: 'utf8' }).status === 0
        || spawnSync('pgrep', ['-f', 'steamwebhelper'], { encoding: 'utf8' }).status === 0;
}

function tool(name) {
    return spawnSync('sh', ['-c', 'command -v ' + name], { encoding: 'utf8' });
}

// The mod the replay needs. A stated folder wins, then a release archive, and
// when the repository holds neither the viewer is built with HEMTT, because the
// released viewer now lives outside this repository.
function resolveMod(work, stated) {
    const folder = stated !== '' ? stated : MOD_DIR;
    if (folder !== '') {
        presence('the mod folder', folder);
        if (!fs.existsSync(path.join(folder, 'addons'))) {
            throw new Missing('the mod folder holds no addons directory: ' + folder);
        }
        console.log('  mod      ' + path.resolve(folder) + ' (stated)');
        return folder;
    }
    const releases = path.join(REPO, 'releases');
    const archives = fs.existsSync(releases)
        ? fs.readdirSync(releases).filter(name => /^dr-.*\.zip$/.test(name)).sort()
        : [];
    if (archives.length !== 0) {
        const archive = path.join(releases, archives[archives.length - 1]);
        if (tool('unzip').status !== 0) {
            throw new Missing('unzip is not on the path, so ' + archive + ' cannot be unpacked');
        }
        const area = path.join(work, 'mod');
        fs.mkdirSync(area, { recursive: true });
        const unpacked = spawnSync('unzip', ['-q', '-o', archive, '-d', area], { encoding: 'utf8' });
        if (unpacked.status !== 0) {
            throw new Missing('unzip refused ' + archive + ': ' + (unpacked.stderr || '').trim());
        }
        const mod = path.join(area, '@dr');
        if (!fs.existsSync(path.join(mod, 'addons'))) {
            throw new Missing('the archive holds no addons directory: ' + archive);
        }
        console.log('  mod      ' + mod + ' (from ' + path.basename(archive) + ')');
        return mod;
    }
    if (tool('hemtt').status !== 0) {
        throw new Missing('no mod folder was stated (--mod), ' + releases + ' holds no dr-*.zip archive, '
            + 'and hemtt is not on the path, so the viewer cannot be built');
    }
    console.log('  build    no mod folder and no release archive, so the viewer is built with HEMTT');
    console.log('  build    node viewer/generate-hemtt.cjs "' + GAME_DIR + '"');
    const generated = spawnSync(process.execPath, [path.join(REPO, 'viewer/generate-hemtt.cjs'), GAME_DIR], {
        cwd: REPO,
        encoding: 'utf8'
    });
    if (generated.status !== 0) {
        throw new Missing('viewer/generate-hemtt.cjs refused ' + GAME_DIR + ': ' + (generated.stderr || '').trim());
    }
    const built = spawnSync('hemtt', ['build'], { cwd: REPO, encoding: 'utf8' });
    if (built.status !== 0) {
        throw new Missing('hemtt build refused: ' + (built.stderr || built.stdout || '').trim().slice(0, 400));
    }
    const mod = path.join(REPO, '.hemttout/build');
    if (!fs.existsSync(path.join(mod, 'addons'))) {
        throw new Missing('the HEMTT build wrote no addons directory: ' + mod);
    }
    console.log('  mod      ' + mod + ' (built for ' + GAME_DIR + ')');
    return mod;
}

// --------------------------------------------------------------- the mission

// The copy differs in two members. The probe mode is the runtime file this
// repository ships, and the init states the variable it gates on and compiles
// it. The replay's own playback code is untouched.
const PROBE_FILE = 'replay\\probe.sqf';

// The copy differs in two members and in nothing else. It sets the variable the
// probe mode gates on, it states each setting the run names, and it compiles the
// probe mode. Every pass the release runs is left on, because the warm pass is
// where the last two runtime faults lived and a probe that skipped it would not
// have found them.
//
// The pairs are stated twice on purpose: `replay\bootstrap.sqf` is spawned and
// resets its own defaults after init.sqf ends (it sets BRP_hud to true), so a
// gate read during the warm pass needs the assignment, and a gate the bootstrap
// resets needs `BRP_probeSettings`, which the probe applies once the replay is
// loaded. Without the second write a run that stated BRP_hud=false would weigh a
// HUD that was still on.
// The seek is a mission variable of its own: the probe applies it after the
// first frame runs, so it cannot be folded into the settings pairs, which the
// probe applies before it plays.
function probeInit(settings, seek) {
    const stated = (settings || [])
        .map(setting => setting.name + ' = ' + setting.value + ';\n')
        .join('');
    const pairs = '[' + (settings || [])
        .map(setting => '["' + setting.name + '","' + setting.value.split('"').join('""') + '"]')
        .join(',') + ']';
    return '// Probe copy: the replay starts and ends itself and states what it did.\n'
        + 'BRP_probe = true;\n'
        + (seek === undefined || seek === null || seek === 0 ? '' : 'BRP_probeSeek = ' + seek + ';\n')
        + ((settings || []).length === 0 ? '' : 'BRP_probeSettings = ' + pairs + ';\n')
        + stated
        + 'call compile preprocessFileLineNumbers "' + PROBE_FILE + '";\n';
}

// A `--set` pair states a mission variable and the SQF value it takes. The name is
// an identifier so the line it writes is a statement, and the probe's own gate is
// refused because a run that turned it off could never report what it measured.
function settingOf(pair) {
    if (typeof pair !== 'string') throw new Absent('--set states NAME=VALUE, and none is stated');
    const at = pair.indexOf('=');
    if (at <= 0) throw new Absent('a setting is NAME=VALUE, and `' + pair + '` is not');
    const name = pair.slice(0, at).trim();
    const value = pair.slice(at + 1).trim();
    if (!/^[A-Za-z_][A-Za-z0-9_]*$/.test(name)) {
        throw new Absent('a setting name is an identifier, and `' + name + '` is not');
    }
    if (name === 'BRP_probe') {
        throw new Absent('BRP_probe is the probe gate and cannot be set');
    }
    if (value === '') throw new Absent('the setting `' + name + '` states no value');
    return { name, value };
}


// A stated duration: a whole number of milliseconds greater than zero. The
// forced display states a replay time and how long it stays open, and zero
// would open a display and close it in the same frame.
function millisecondsOf(text, option) {
    const value = Number(text);
    if (text === undefined || String(text).trim() === '' || !Number.isFinite(value)) {
        throw new Absent(option + ' states milliseconds, and `' + text + '` is not a number');
    }
    if (!Number.isInteger(value) || value <= 0) {
        throw new Absent(option + ' states a whole number of milliseconds above 0, and `' + text + '` is not');
    }
    return value;
}

// A stated seek: a whole number of milliseconds into the replay. A negative
// timecode is refused because it asks for a window before the recording, and a
// fraction is refused because the replay clock is whole milliseconds.
function seekOf(text) {
    const value = Number(text);
    if (text === undefined || String(text).trim() === '' || !Number.isFinite(value)) {
        throw new Absent('--seek states a timecode in milliseconds, and `' + text + '` is not a number');
    }
    if (!Number.isInteger(value) || value < 0) {
        throw new Absent('--seek states a whole number of milliseconds from 0, and `' + text + '` is not');
    }
    return value;
}

// The recorded wind vector a drift run weighs against, stated as `x,y` in m/s.
function driftOf(text) {
    const parts = String(text === undefined ? '' : text).split(',').map(Number);
    if (parts.length !== 2 || parts.some(value => !Number.isFinite(value))) {
        throw new Absent('--drift states the recorded wind vector as x,y in m/s, and `' + text + '` is not');
    }
    return parts;
}

// A stated server port. The server also takes the port above it for Steam
// queries, so a statement outside the range is refused before a launch.
function portOf(text) {
    const value = Number(text);
    if (text === undefined || String(text).trim() === '' || !Number.isInteger(value)) {
        throw new Absent('--port states a whole number, and `' + text + '` is not');
    }
    if (value < 1 || value > 65534) {
        throw new Absent('--port takes a port from 1 to 65534, and `' + text + '` is outside it');
    }
    return value;
}

// A replay embeds the runtime it was exported with, so an archive can hold code
// from before a fix. The warm-up pass and the powertrain controller are the files
// the copy takes from this checkout, because the archived replays here were
// exported before those fixes and the probe must weigh them as the repository
// ships them. Every other runtime file stays as the archive holds it, because the
// page layout of an older export is read only by the runtime of its own day.
// Files the probe weighs from the checkout rather than the archive. The whole
// runtime travels together, because a moved function breaks when half of it is
// new: shipping the checkout's HUD without its pause.sqf once lost
// BRP_fnc_pausedState mid-playback. The page reader is the one exception: an
// archive patches replay\read117.sqf at export to decode its own compact pages,
// so the reader and the export must stay a pair.
const SHIPPED = (() => {
    const skip = new Set(['read117.sqf']);
    const dir = path.join(REPO, 'producer/runtime/replay');
    return fs.readdirSync(dir).filter(name => name.endsWith('.sqf') && !skip.has(name)).sort();
})();
// A fidelity run needs the two files the sampler lives in. The archived replay
// was exported before them, so the run ships both from this checkout; the gate
// stays off in every other run.
const FIDELITY = ['bootstrap.sqf', 'fidelity.sqf'];

function shippedRuntime() {
    const root = path.join(REPO, 'producer/runtime/replay');
    const files = new Map();
    for (const name of SHIPPED) {
        files.set(('replay\\' + name).toLowerCase(), path.join(root, name));
    }
    return files;
}

// The revision this checkout states, or empty when the file that states it is
// absent, which is stated in the runtime row and never fails the run.
function checkoutRevision() {
    const file = path.join(REPO, 'producer/runtime/replay/version.sqf');
    if (!fs.existsSync(file)) return { revision: '', absent: true };
    const found = fs.readFileSync(file, 'utf8').match(/BRP_runtimeRevision\s*=\s*"([^"]*)"/);
    return { revision: found === null ? '' : found[1], absent: found === null };
}

// The revision the archive states, as the exporter wrote it in the manifest.
function archiveRevision(entries) {
    const manifest = entries.find(entry => entry.name.toLowerCase() === 'replay\\manifest.sqf');
    if (manifest === undefined) return '';
    return manifestRevision(unpack(manifest).toString('utf8'));
}

// What the run does about the runtime: ship the checkout's files over the
// archive's, or weigh the archive exactly as it was built. The decision is
// always stated, because a silent ship would let a stale replay pass.
function runtimePlan(policy, archive, checkout) {
    const revision = checkout.revision;
    const states = checkout.absent
        ? 'the checkout states no producer/runtime/replay/version.sqf'
        : 'checkout ' + revision;
    if (policy === 'archive') {
        return {
            ship: false,
            text: 'policy archive: the replay was weighed as built, archive '
                + (archive === '' ? 'states no revision' : archive) + ', ' + states
        };
    }
    if (policy === 'checkout') {
        return {
            ship: true,
            text: 'policy checkout: ' + SHIPPED.length + ' file(s) shipped from the checkout, archive '
                + (archive === '' ? 'states no revision' : archive) + ', ' + states
        };
    }
    if (checkout.absent) {
        return {
            ship: true,
            text: 'policy auto: ' + states + ', so ' + SHIPPED.length + ' file(s) shipped, archive '
                + (archive === '' ? 'states no revision' : archive)
        };
    }
    if (archive === revision) {
        return {
            ship: false,
            text: 'policy auto: archive matches ' + revision + ', nothing shipped'
        };
    }
    return {
        ship: true,
        text: 'policy auto: ' + (archive === ''
            ? 'the archive states no revision'
            : 'archive ' + archive + ' differs from ' + revision)
            + ', shipped ' + SHIPPED.length + ' file(s) from ' + revision + ': ' + SHIPPED.join(', ')
    };
}

function probeCopy(input, destination, probeSource, settings, ship, seek, fidelity) {
    const entries = openPbo(input);
    const named = entries.find(entry => entry.name.toLowerCase() === 'init.sqf');
    if (named === undefined) throw new Absent('the replay holds no init.sqf, so it is not an exported replay mission');
    const probe = fs.readFileSync(probeSource);
    const shipped = shippedRuntime();
    shipped.set(PROBE_FILE.toLowerCase(), probeSource);
    if (fidelity) {
        for (const name of FIDELITY) {
            shipped.set(('replay\\' + name).toLowerCase(), path.join(REPO, 'producer/runtime/replay', name));
        }
    }
    const written = [];
    let changed = 0;
    let refreshed = 0;
    let added = 0;
    for (const entry of entries) {
        const data = unpack(entry);
        const key = entry.name.toLowerCase();
        if (entry === named) {
            changed += 1;
            written.push(member(entry.name, Buffer.concat([Buffer.from(probeInit(settings, seek)), data])));
        } else if (key === PROBE_FILE.toLowerCase()) {
            changed += 1;
            written.push(member(entry.name, probe));
        } else if (ship && shipped.has(key)) {
            refreshed += 1;
            written.push(member(entry.name, fs.readFileSync(shipped.get(key))));
        } else {
            written.push(member(entry.name, data));
        }
    }
    for (const [key, source] of shipped) {
        if (written.some(entry => entry.name.toLowerCase() === key)) continue;
        if (key === PROBE_FILE.toLowerCase()) changed += 1;
        else added += 1;
        written.push(member(key, fs.readFileSync(source)));
    }
    savePbo(destination, written);
    return { members: entries.length, injected: changed, refreshed, added, shipped: shipped.size };
}

function worldOf(input, entries) {
    const manifest = entries.find(entry => entry.name.toLowerCase() === 'replay\\manifest.sqf');
    if (manifest !== undefined) {
        const text = unpack(manifest).toString('utf8');
        const found = text.match(/^\s*\[\s*1\s*,\s*"([A-Za-z0-9_]+)"/);
        if (found) return found[1];
    }
    const named = path.basename(input).match(/\.([A-Za-z0-9_]+)\.pbo$/i);
    if (named) return named[1];
    throw new Absent('the terrain is unstated: the manifest holds no world and the file name holds no suffix');
}

function durationOf(input) {
    const manifest = openPbo(input).find(entry => entry.name.toLowerCase() === 'replay\\manifest.sqf');
    if (manifest === undefined) return null;
    const found = unpack(manifest).toString('utf8').match(/^\s*\[\s*1\s*,\s*"[^"]*"\s*,\s*"[^"]*"\s*,\s*(\d+)/);
    return found ? Number(found[1]) : null;
}

// Written when the profile folder is created, so a stated window size reaches
// the file rather than the value the module held at load.
function profileText(fullscreen) {
    // Mode 2 is borderless windowed fullscreen, which is what the operator's own
    // profile states and what gives a native 1920x1080. Modes 0 and 1 stay at
    // 1024x768 under this prefix whatever the profile says.
    return 'language="English";\n'
    + 'displayMode=' + (fullscreen ? 2 : 0) + ';\n'
    + 'winX=' + WINDOW.x + ';\n'
    + 'winY=' + WINDOW.y + ';\n'
    + 'winWidth=' + WINDOW.width + ';\n'
    + 'winHeight=' + WINDOW.height + ';\n'
    + 'winDefWidth=' + WINDOW.width + ';\n'
    + 'winDefHeight=' + WINDOW.height + ';\n'
    + 'fullScreenWidth=' + WINDOW.width + ';\n'
    + 'fullScreenHeight=' + WINDOW.height + ';\n'
    + 'renderWidth=' + WINDOW.width + ';\n'
    + 'renderHeight=' + WINDOW.height + ';\n';
}

// ------------------------------------------------------------- the client

function launch(options) {
    const environment = Object.assign({}, process.env, {
        STEAM_COMPAT_DATA_PATH: path.dirname(PREFIX),
        STEAM_COMPAT_CLIENT_INSTALL_PATH: STEAM_ROOT,
        SteamAppId: STEAM_APP,
        SteamGameId: STEAM_APP,
        WINEDEBUG: '-all'
    });
    const command = [
        PROTON,
        'run',
        path.join(GAME_DIR, BINARY)
    ];
    // A borderless window keeps its own size under Wine, so a size stated in the
    // profile is not honoured. Fullscreen takes the display's mode instead.
    if (!options.fullscreen) command.push('-window', '-noWindowBorder', '-posX=' + WINDOW.x, '-posY=' + WINDOW.y);
    command.push(
        '-noSplash',
        '-skipIntro',
        '-noPause',
        '-world=' + options.world,
        '-mod=' + windows(options.mod),
        '-profiles=' + windows(options.profiles),
        '-autotest=' + windows(options.cfg)
    );
    if (!options.sound) command.push('-nosound');
    return spawn(command[0], command.slice(1), {
        cwd: GAME_DIR,
        env: environment,
        stdio: 'ignore',
        detached: true
    });
}

// The report roots Proton writes below the prefix, and the profile directory
// the launch states, because the client takes the newest of either. A server
// writes its report where its profile states and nowhere else.
function reportRoots(options) {
    if (options.server) return [options.profiles];
    const roots = [options.profiles];
    const users = path.join(PREFIX, 'drive_c', 'users');
    if (fs.existsSync(users)) {
        for (const user of fs.readdirSync(users)) {
            const root = path.join(users, user, 'AppData', 'Local', GAME_NAME);
            if (fs.existsSync(root)) roots.push(root);
        }
    }
    return roots;
}

function reports(options, since) {
    const found = [];
    for (const root of reportRoots(options)) {
        for (const name of fs.readdirSync(root)) {
            if (!/\.rpt$/i.test(name)) continue;
            const file = path.join(root, name);
            let stat;
            try {
                stat = fs.statSync(file);
            } catch {
                continue;
            }
            if (stat.mtimeMs >= since) found.push({ file, mtime: stat.mtimeMs });
        }
    }
    return found.sort((left, right) => left.mtime - right.mtime);
}

function stopClient(child) {
    if (child !== null && child.pid !== undefined) {
        try {
            process.kill(-child.pid, 'SIGTERM');
        } catch {
            // The launcher is already gone.
        }
        for (let wait = 0; wait < 80; wait += 1) {
            if (child.exitCode !== null) break;
            sleep(250);
        }
        try {
            process.kill(-child.pid, 'SIGKILL');
        } catch {
            // The group is already gone.
        }
    }
    // Proton puts the game in its own session, so the launcher's group does not
    // hold it. This run refused to start beside a client, so every one it finds
    // now is the one it started.
    // The game can appear a moment after its launcher goes, so the sweep runs a
    // full budget and states what is left rather than trusting one empty read.
    for (let wait = 0; wait < 12; wait += 1) {
        for (const entry of clientRunning()) {
            try {
                process.kill(Number(entry.split(' ')[0]), 'SIGKILL');
            } catch {
                // The process went between the read and the signal.
            }
        }
        sleep(500);
    }
    return clientRunning().length === 0;
}

// --------------------------------------------------------------- the server

// The UDP ports the kernel already holds. Bound sockets are listed in
// /proc/net, so a free pair is read rather than probed: a synchronous bind is
// not offered by this Node version.
function boundPorts() {
    const ports = new Set();
    for (const file of ['/proc/net/udp', '/proc/net/udp6']) {
        let text;
        try {
            text = fs.readFileSync(file, 'utf8');
        } catch {
            continue;
        }
        for (const line of text.split('\n').slice(1)) {
            const columns = line.trim().split(/\s+/);
            if (columns.length < 2) continue;
            const local = columns[1];
            const at = local.lastIndexOf(':');
            if (at < 0) continue;
            ports.add(parseInt(local.slice(at + 1), 16));
        }
    }
    return ports;
}

// The game takes the stated port and the one above it, so both are weighed. Two
// servers run at once on two ports, which is why a busy port is skipped rather
// than refused.
function freePort() {
    const busy = boundPorts();
    for (let port = 2302; port < 2402; port += 1) {
        if (!busy.has(port) && !busy.has(port + 1)) return port;
    }
    throw new Missing('no pair of free UDP ports between 2302 and 2402');
}

// The first free pair at or above a stated port, so a second run can start
// beside the first without touching its sockets.
function nextFreePort(from) {
    const busy = boundPorts();
    for (let port = from; port < 2402; port += 1) {
        if (!busy.has(port) && !busy.has(port + 1)) return port;
    }
    throw new Missing('no second pair of free UDP ports above ' + from);
}

// The server's rotation states the mission it starts. The run writes its own
// config, so it needs no file from the machine and cannot pick up a mission
// somebody else staged.
function serverConfig(name) {
    // `persistent` is what lets -autoInit start the mission: the server refuses
    // to auto-initialise a mission it would not remember.
    return 'hostname = "drewski-probe";\n'
        + 'password = "";\n'
        + 'passwordAdmin = "";\n'
        + 'maxPlayers = 2;\n'
        + 'persistent = 1;\n'
        + 'voteThreshold = 0;\n'
        + 'BattlEye = 0;\n'
        + 'verifySignatures = 0;\n'
        + 'kickDuplicate = 0;\n'
        + 'allowedFilePatching = 0;\n'
        + 'class Missions\n{\n'
        + '\tclass Probe\n\t{\n'
        + '\t\ttemplate = "' + name + '";\n'
        + '\t\tdifficulty = "Recruit";\n'
        + '\t};\n'
        + '};\n';
}

function serverBasicConfig() {
    return 'language="English";\n'
        + 'adapter=-1;\n'
        + 'class sockets\n{\n\tmaxPacketSize = 1400;\n};\n';
}

// The server runs from its own install, with its own steamclient, so `HOME`
// points at an empty folder the run owns: a real home here points at a prefix
// and at Steam state that the server must not read.
function launchServer(options) {
    const command = [
        path.join(SERVER_DIR, SERVER_BINARY),
        '-server',
        '-nosound',
        '-noPause',
        '-noSplash',
        '-config=' + options.config,
        '-cfg=' + options.basic,
        '-profiles=' + options.profiles,
        '-name=' + options.profileName,
        '-mpmissions=' + options.missions,
        '-autoInit',
        '-port=' + options.port
    ];
    if (options.mod !== '') command.push('-mod=' + options.mod);
    // The dedicated server writes its log to the console, not to a report file,
    // so the run reads the file it redirected the console into.
    const log = fs.openSync(options.log, 'w');
    const child = spawn(command[0], command.slice(1), {
        cwd: SERVER_DIR,
        env: Object.assign({}, process.env, { HOME: options.home }),
        stdio: ['ignore', log, log],
        detached: true
    });
    fs.closeSync(log);
    return child;
}

// A live server, by the image the kernel states and by the profile folder it
// holds open. The command line is never read: it would match the reader.
function serverProcesses(profiles) {
    const found = [];
    for (const entry of fs.readdirSync('/proc')) {
        if (!/^\d+$/.test(entry)) continue;
        const pid = Number(entry);
        if (pid === process.pid) continue;
        let image;
        try {
            image = fs.readlinkSync('/proc/' + pid + '/exe');
        } catch {
            continue;
        }
        if (path.basename(image) !== SERVER_BINARY) continue;
        let mine = false;
        try {
            for (const fd of fs.readdirSync('/proc/' + pid + '/fd')) {
                let target;
                try {
                    target = fs.readlinkSync('/proc/' + pid + '/fd/' + fd);
                } catch {
                    continue;
                }
                if (target.startsWith(profiles)) {
                    mine = true;
                    break;
                }
            }
        } catch {
            continue;
        }
        if (mine) found.push(pid);
    }
    return found;
}

function stopServer(child, profiles) {    if (child !== null && child.pid !== undefined) {
        try {
            process.kill(-child.pid, 'SIGTERM');
        } catch {
            // The server is already gone.
        }
    }
    for (let wait = 0; wait < 40; wait += 1) {
        if (serverProcesses(profiles).length === 0) break;
        sleep(250);
    }
    for (const pid of serverProcesses(profiles)) {
        try {
            process.kill(pid, 'SIGKILL');
        } catch {
            // The server went between the read and the signal.
        }
    }
    for (let wait = 0; wait < 12; wait += 1) {
        if (serverProcesses(profiles).length === 0) break;
        sleep(500);
    }
    return serverProcesses(profiles).length === 0;
}

// ---------------------------------------------------------------- the pair

// The first sample that differs between two runs, or an empty string. Equality
// is exact: the sampler ticks on the replay clock, so two runs of one replay
// must state the same tick times and the same values.
function fidDifference(one, two) {
    if (one.length !== two.length) {
        return 'run 1 states ' + one.length + ' samples and run 2 states ' + two.length;
    }
    for (let index = 0; index < one.length; index += 1) {
        const left = JSON.stringify(one[index]);
        const right = JSON.stringify(two[index]);
        if (left !== right) return 'sample ' + index + ': ' + left + ' and ' + right;
    }
    return '';
}

function pairRow(difference, count) {
    const ok = count > 0 && difference === '';
    return {
        check: 'pair',
        expected: 'both runs report the same FID samples, and each states at least one',
        measured: ok ? count + ' samples, identical' : (count === 0 ? 'no FID samples' : difference),
        ok,
    };
}

// Two servers at once on one replay, then an exact comparison of the samples
// they state. Each run is the same command a single server run makes, so the
// rows and the exit codes are the ones a reader already knows.
function pairRuns(options, input) {
    const fidelity = require('./fidelity-diff.cjs');
    const work = fs.mkdtempSync(path.join(os.tmpdir(), 'replay-pair-'));
    const first = options.port === 0 ? freePort() : options.port;
    const second = nextFreePort(first + 2);
    const runs = [first, second].map((port, index) => ({
        port,
        log: path.join(work, 'run-' + (index + 1) + '.log'),
        child: null,
        report: null,
        text: ''
    }));
    const cleanup = () => {
        if (!options.keep) {
            try {
                fs.rmSync(work, { recursive: true, force: true });
            } catch {
                // A directory the run could not remove is stated by the caller.
            }
        }
    };
    const argumentsFor = (port) => {
        const list = [path.join(__dirname, 'probe-replay.cjs'), input, '--server', '--fidelity',
            '--port', String(port), '--runtime', options.runtime, '--timeout', String(options.timeout), '--keep'];
        if (options.mod !== '') list.push('--mod', options.mod);
        if (options.seek !== null) list.push('--seek', String(options.seek));
        for (const setting of options.settings) list.push('--set', setting.name + '=' + setting.value);
        return list;
    };

    try {
        for (const run of runs) {
            const log = fs.openSync(run.log, 'w');
            run.child = spawn(process.execPath, argumentsFor(run.port), {
                stdio: ['ignore', log, log],
                detached: false
            });
            fs.closeSync(log);
        }
        const started = Date.now();
        const bound = options.timeout * 1000;
        // A run is finished when its last line is written. The exit code alone
        // is not enough: a synchronous wait never turns the event loop, so the
        // exit event can stay unread while the processes are already gone.
        const finished = (run) => {
            if (run.child.exitCode !== null) return true;
            try {
                return fs.readFileSync(run.log, 'utf8').includes('from launch to exit');
            } catch {
                return false;
            }
        };
        while (Date.now() - started < bound && runs.some(run => !finished(run))) sleep(200);
        // Each run states its own verdict in its log, which is what the reader
        // sees. The exit code is taken from that line: a synchronous wait never
        // turns the event loop, so a child's exit code can stay unread.
        const codes = [];
        for (const run of runs) {
            if (!finished(run)) {
                try {
                    process.kill(run.child.pid, 'SIGTERM');
                } catch {
                    // The child is already gone.
                }
            }
            const log = fs.readFileSync(run.log, 'utf8');
            const verdict = log.match(/^\s+verdict\s+(pass|fail)$/m);
            codes.push(verdict === null ? 4 : verdict[1] === 'pass' ? 0 : 4);
            const found = log.match(/^\s+report\s+(\S+)$/m);
            if (found !== null) {
                run.report = found[1];
                run.text = fs.readFileSync(run.report, 'utf8');
            }
        }
        // A run whose rows failed is still compared: the comparison is what the
        // command exists for, and its own exit code carries the failures.
        const failed = runs.findIndex(run => run.report === null);
        if (failed >= 0) {
            const run = runs[failed];
            const tail = fs.existsSync(run.log) ? fs.readFileSync(run.log, 'utf8').trim().split('\n').slice(-6) : [];
            console.error('probe-replay: run ' + (failed + 1) + ' on port ' + run.port
                + ' did not produce a verdict (exit ' + codes[failed] + ')');
            for (const line of tail) console.error('  ' + line);
            return codes[failed] === 0 ? 4 : codes[failed];
        }

        const results = runs.map((run, index) => judge(parseReport(run.text), {
            fallback: options.fallback,
            seek: options.seek,
            runtime: 'run ' + (index + 1) + ' (port ' + run.port + ') stated policy ' + options.runtime
        }));
        for (const result of results) {
            console.log('');
            console.log(table(result));
        }
        // parseFidLines returns the samples beside the census and the cut count.
        const samples = runs.map(run => {
            const parsed = fidelity.parseFidLines(run.text);
            return Array.isArray(parsed) ? parsed : parsed.samples;
        });
        const difference = fidDifference(samples[0], samples[1]);
        const row = pairRow(difference, samples[0].length);
        console.log('');
        console.log(table({ rows: [row], pass: row.ok, code: row.ok ? 0 : 4 }));
        console.log('  ports  ' + runs.map(run => run.port).join(' and ')
            + ', ' + samples[0].length + ' and ' + samples[1].length + ' samples');
        const ok = row.ok && results.every(result => result.pass);
        return ok ? 0 : 4;
    } finally {
        cleanup();
    }
}

function capture(paths, name) {
    if (tool('spectacle').status !== 0) return null;
    const file = path.join(paths, name + '.png');
    const taken = spawnSync('spectacle', ['-b', '-n', '-a', '-o', file], { encoding: 'utf8', timeout: 60000 });
    if (taken.status !== 0 || !fs.existsSync(file)) return null;
    return file;
}

// --------------------------------------------------------------- the command

function parseArguments(argv) {
    const options = {
        replay: '', keep: false, capture: false, fallback: 'strict', sound: false,
        timeout: DEFAULT_TIMEOUT, stated: false, mod: '', settings: [], runtime: 'auto',
        seek: null, fidelity: false, server: false, port: 0, pair: false, play: false,
        openDisplay: null, openFor: 10000, openForStated: false,
        drift: null, driftWindow: DRIFT_WINDOW, fullscreen: false, windowStated: false
    };
    const rest = argv.slice(2);
    for (let index = 0; index < rest.length; index += 1) {
        const argument = rest[index];
        if (argument === '--keep') options.keep = true;
        else if (argument === '--capture') options.capture = true;
        // Playback in a room has sound, and a sound device costs frames that a
        // silent run never pays. `--sound` launches without `-nosound`, so a run
        // can weigh playback as the unit hears it. The default stays silent, so
        // a run's numbers compare with the ones already recorded.
        else if (argument === '--sound') options.sound = true;
        else if (argument === '--allow-fallback') options.fallback = 'allow';
        else if (argument === '--seek') options.seek = seekOf(rest[index += 1]);
        else if (argument.startsWith('--seek=')) options.seek = seekOf(argument.slice('--seek='.length));
        // The fidelity gate is off in every other run: a normal replay carries no
        // FID line at all, and the sampler file is not compiled.
        else if (argument === '--fidelity') options.fidelity = true;
        // The forced display is off unless a replay time is stated. It is the
        // only route: a statement carried through `--set` is rejected by the
        // engine, and `--open-for` states how long the display stays open.
        else if (argument === '--open-display') options.openDisplay = millisecondsOf(rest[index += 1], '--open-display');
        else if (argument.startsWith('--open-display=')) options.openDisplay = millisecondsOf(argument.slice('--open-display='.length), '--open-display');
        else if (argument === '--open-for') {
            options.openFor = millisecondsOf(rest[index += 1], '--open-for');
            options.openForStated = true;
        } else if (argument.startsWith('--open-for=')) {
            options.openFor = millisecondsOf(argument.slice('--open-for='.length), '--open-for');
            options.openForStated = true;
        }
        else if (argument === '--timeout') {
            options.timeout = Number(rest[index += 1]);
            options.stated = true;
        } else if (argument.startsWith('--timeout=')) {
            options.timeout = Number(argument.split('=')[1]);
            options.stated = true;
        }
        else if (argument === '--mod') options.mod = rest[index += 1] || '';
        else if (argument === '--window') {
            const size = /^(\d+)x(\d+)$/.exec(rest[index += 1] || '');
            if (!size) throw new Absent('--window states WIDTHxHEIGHT, and the value given is not');
            WINDOW = { x: 0, y: 0, width: Number(size[1]), height: Number(size[2]) };
            options.windowStated = true;
        }
        else if (argument === '--fullscreen') options.fullscreen = true;
        else if (argument === '--drift') options.drift = driftOf(rest[index += 1]);
        else if (argument.startsWith('--drift=')) options.drift = driftOf(argument.slice('--drift='.length));
        else if (argument === '--drift-window') options.driftWindow = Number(rest[index += 1]);
        else if (argument.startsWith('--drift-window=')) options.driftWindow = Number(argument.slice('--drift-window='.length));
        else if (argument === '--server') options.server = true;
        else if (argument === '--pair') {
            options.pair = true;
            options.server = true;
            options.fidelity = true;
        } else if (argument === '--play') {
            options.play = true;
            options.server = true;
            options.replay = rest[index += 1] || '';
            if (options.replay === '') throw new Absent('--play states the replay it plays');
        } else if (argument.startsWith('--play=')) {
            options.play = true;
            options.server = true;
            options.replay = argument.slice('--play='.length);
            if (options.replay === '') throw new Absent('--play states the replay it plays');
        }
        else if (argument === '--port') options.port = portOf(rest[index += 1]);
        else if (argument.startsWith('--port=')) options.port = portOf(argument.slice('--port='.length));
        else if (argument.startsWith('--mod=')) options.mod = argument.split('=')[1];
        else if (argument === '--runtime') options.runtime = rest[index += 1] || '';
        else if (argument.startsWith('--runtime=')) options.runtime = argument.split('=')[1];
        else if (argument === '--set') options.settings.push(settingOf(rest[index += 1]));
        else if (argument.startsWith('--set=')) options.settings.push(settingOf(argument.slice('--set='.length)));
        else if (argument.startsWith('--')) throw new Absent('unknown option `' + argument + '`');
        else if (options.replay === '') options.replay = argument;
        else throw new Absent('one replay at a time, and `' + argument + '` is a second');
    }
    if (options.mod === undefined || options.mod === '') options.mod = '';
    if (!['auto', 'archive', 'checkout'].includes(options.runtime)) {
        throw new Absent('--runtime takes auto, archive or checkout, and `' + options.runtime + '` is none of them');
    }
    if (!Number.isFinite(options.timeout) || options.timeout <= 0) {
        throw new Absent('the timeout must be a positive number of seconds');
    }
    // A capture is a picture of a client window, which a server does not have.
    if (options.server && options.capture) {
        throw new Absent('--capture reads a client window, so it cannot be used with --server');
    }
    if (!options.server && options.port !== 0) {
        throw new Absent('--port states the dedicated server port, so it needs --server');
    }
    if (options.openForStated && options.openDisplay === null) {
        throw new Absent('--open-for states how long a forced display stays open, so it needs --open-display');
    }
    return options;
}

function main(argv) {    let options;
    try {
        options = parseArguments(argv);
    } catch (error) {
        console.error('probe-replay: ' + error.message);
        return 2;
    }
    if (options.replay === '') {
        console.error('probe-replay: state one replay: node validation/probe-replay.cjs <replay.pbo> [--server [--port <n>]] [--keep] [--seek <ms>] [--timeout <s>] [--set NAME=VALUE]...');
        return 2;
    }
    if (options.fidelity && !options.settings.some(setting => setting.name === 'BRP_fidelity')) {
        options.settings.push({ name: 'BRP_fidelity', value: 'true' });
    }
    // The forced display is stated the same way a gate is: two mission variables
    // that the probe reads, so the run needs no statement in init.sqf.
    if (options.openDisplay !== null) {
        options.settings.push({ name: 'BRP_probeOpenAt', value: String(options.openDisplay) });
        options.settings.push({ name: 'BRP_probeOpenFor', value: String(options.openFor) });
    }
    const input = path.resolve(options.replay);
    if (!fs.existsSync(input)) {
        console.error('probe-replay: no file at ' + input);
        return 2;
    }

    // A prerequisite the run cannot supply is named, never assumed.
    try {
        if (options.server) {
            presence('the server', path.join(SERVER_DIR, SERVER_BINARY));
        } else {
            presence('the client', path.join(GAME_DIR, BINARY));
            presence('Proton', PROTON);
            presence('the prefix', PREFIX);
        }
    } catch (error) {
        console.error('probe-replay: ' + error.message);
        return 3;
    }
    let entries;
    try {
        entries = openPbo(input);
    } catch (error) {
        console.error('probe-replay: ' + path.basename(input) + ' is not a replay PBO: ' + error.message);
        return 2;
    }
    // The bound comes from the replay's own manifest, the same member the copy
    // carries, so a stated bound that cannot outlast the replay is refused
    // before any client starts and never depends on the machine's state.
    const durationMs = durationOf(input);
    // A seek is checked against the replay's own duration before any client
    // starts: a window beyond the end could never be measured, and a window of
    // no length could not produce a verdict.
    if (options.seek !== null) {
        if (durationMs === null) {
            console.error('probe-replay: --seek needs a replay whose manifest states a duration, and this one states none');
            return 2;
        }
        if (options.seek >= durationMs) {
            console.error('probe-replay: the seek is ' + options.seek + ' ms and the replay is '
                + durationMs + ' ms, so there is no window to measure');
            return 2;
        }
        if (durationMs - options.seek < SEEK_MINIMUM) {
            console.error('probe-replay: the seek leaves ' + (durationMs - options.seek)
                + ' ms of window, and a run needs at least ' + SEEK_MINIMUM + ' ms');
            return 2;
        }
    }
    const minimum = boundFor(durationMs, options.seek);
    if (options.stated && options.timeout < minimum) {
        console.error('probe-replay: the replay is ' + Math.round((durationMs || 0) / 1000)
            + ' s and this run needs at least ' + minimum + ' s (the window'
            + (options.seek === null ? '' : ' from ' + options.seek + ' ms')
            + ', ' + LOAD_ALLOWANCE + ' s to reach the first frame and ' + RUN_SLACK + ' s of slack); '
            + 'state --timeout ' + minimum + ' or more');
        return 2;
    }

    // Two servers at once, then an exact comparison of what they sampled. It
    // is its own command because it reads two reports, not one.
    if (options.pair) {
        try {
            return pairRuns(options, input);
        } catch (error) {
            console.error('probe-replay: ' + error.message);
            return error instanceof Missing ? 3 : 4;
        }
    }

    // A server needs no display, so it neither checks for one nor for Steam:
    // it runs from its own install with its own steamclient.
    if (!options.server) {
        const busy = clientRunning();
        if (busy.length !== 0) {
            console.error('probe-replay: a client is already running (' + busy.join(', ')
                + '), so this run would play into the operator\'s window; stop it and run again');
            return 3;
        }
        if (!steamRunning()) {
            console.error('probe-replay: Steam is not running, and the client\'s DRM handshake needs it');
            return 3;
        }
    }

    const run = new Date().toISOString().replace(/[-:]/g, '').replace(/\..*/, 'Z');
    const work = fs.mkdtempSync(path.join(os.tmpdir(), 'replay-probe-'));
    // A client's mission is staged below the Proton prefix because the client
    // reads it from there. A server reads the folder it is told, so its mission
    // stays inside the run's own directory and is removed with it.
    const area = options.server
        ? path.join(work, 'staging')
        : path.join(PREFIX, 'drive_c', 'armaprobe', 'replayprobe-' + run);
    const profiles = path.join(work, 'profiles');
    let child = null;
    const staged = [];
    let bound = 0;
    const outcome = (code) => {
        if (!options.keep) {
            try {
                fs.rmSync(area, { recursive: true, force: true });
            } catch {
                // A directory the run could not remove is stated below.
            }
            fs.rmSync(work, { recursive: true, force: true });
        }
        // The staged mission lives in the server install, so it is removed
        // whatever the run kept.
        for (const path of staged) {
            try {
                fs.rmSync(path, { recursive: true, force: true });
            } catch {
                // A directory the run could not remove is stated by the caller.
            }
        }
        return code;
    };

    try {
        fs.mkdirSync(profiles, { recursive: true });
        fs.writeFileSync(path.join(profiles, 'Arma3.cfg'), profileText(options.fullscreen));
        fs.mkdirSync(area, { recursive: true });

        // The autotest mission resolves as `<name>.<world>`: the engine opens
        // the `.pbo` beside that path, so the copy keeps the terrain suffix and
        // the config states the path without the extension.
        const world = worldOf(input, entries);
        // A server resolves its mission folder against its own install, so the
        // copy is staged there under a name only this run uses, and removed when
        // the run ends.
        // A server resolves its mission folder against its own install, so the
        // copy is staged in a folder only this run uses and removed when the run
        // ends. `persistent` in the config is what lets -autoInit start it.
        const name = (options.server ? 'probe' : 'ReplayProbe') + '.' + world;
        const missionDir = path.join(SERVER_DIR, 'drprobe-' + run + '-' + process.pid);
        const mission = options.server
            ? path.join(missionDir, name + '.pbo')
            : path.join(area, name + '.pbo');
        if (options.server) staged.push(missionDir);
        fs.mkdirSync(path.dirname(mission), { recursive: true });
        const plan = runtimePlan(options.runtime, archiveRevision(entries), checkoutRevision());
        const copy = probeCopy(input, mission, path.join(REPO, 'producer/runtime/replay/probe.sqf'),
            options.settings, plan.ship, options.seek, options.fidelity);

        bound = options.stated ? options.timeout : minimum;

        const cfg = path.join(area, 'autotest.cpp');
        const mod = resolveMod(work, options.mod);
        // The server resolves a mod folder against its own install, so a stated
        // mod outside it is mirrored inside as links to the same files.
        let modArgument = mod;
        if (options.server && mod !== '') {
            const mirror = path.join(SERVER_DIR, 'drprobemod-' + run + '-' + process.pid);
            const addonsIn = path.join(mod, 'addons');
            fs.mkdirSync(path.join(mirror, 'addons'), { recursive: true });
            for (const file of fs.readdirSync(addonsIn)) {
                if (!/\.(pbo|bisign|bikey)$/i.test(file)) continue;
                fs.symlinkSync(path.join(addonsIn, file), path.join(mirror, 'addons', file));
            }
            modArgument = path.basename(mirror);
            staged.push(mirror);
        }
        const port = options.port === 0 ? freePort() : options.port;
        const home = path.join(work, 'home');
        let serverCfg = '';
        let basicCfg = '';
        let profileName = '';
        const serverLog = path.join(work, 'server.log');
        if (options.server) {
            fs.mkdirSync(home, { recursive: true });
            fs.mkdirSync(path.join(profiles, 'probe'), { recursive: true });
            serverCfg = path.join(work, 'server.cfg');
            basicCfg = path.join(work, 'basic.cfg');
            profileName = 'probe';
            fs.writeFileSync(serverCfg, serverConfig(name));
            fs.writeFileSync(basicCfg, serverBasicConfig());
        } else {
            fs.writeFileSync(cfg,
                'class TestMissions\n{\n\tclass ReplayProbe\n\t{\n'
                + '\t\tmission = "C:\\armaprobe\\' + path.basename(area) + '\\' + name + '";\n'
                + '\t};\n};\n');
        }

        console.log('probe-replay: ' + input);
        if (options.server) {
            console.log('  server   ' + path.join(SERVER_DIR, SERVER_BINARY));
            console.log('  port     ' + port);
            console.log('  profiles ' + profiles);
            console.log('  home     ' + home);
            console.log('  config   ' + serverCfg);
        } else {
            console.log('  client   ' + path.join(GAME_DIR, BINARY));
            console.log('  proton   ' + PROTON);
            console.log('  prefix   ' + PREFIX);
        }
        console.log('  terrain  ' + world + (durationMs === null ? '' : ', ' + Math.round(durationMs / 1000) + ' s of replay'));
        console.log('  start    ' + (options.seek === null
            ? '0 ms (the whole recording)'
            : options.seek + ' ms (a seek: the window begins there)')
            + (durationMs === null ? '' : ', ' + Math.round(((durationMs - (options.seek || 0)) / 1000)) + ' s under test'));
        console.log('  bound    ' + bound + ' s' + (options.stated ? ' (stated)' : ' (window + '
            + LOAD_ALLOWANCE + ' s load + ' + RUN_SLACK + ' s slack)'));
        console.log('  copy     ' + mission);
        console.log('  inject   BRP_probe = true and the probe call in init.sqf, replay\\probe.sqf added ('
            + copy.members + ' members repacked, ' + copy.injected + ' changed'
            + (copy.added === 0 ? '' : ', ' + copy.added + ' added') + ')');
        for (const setting of options.settings) {
            console.log('  set      ' + setting.name + ' = ' + setting.value);
        }
        console.log('  runtime  ' + plan.text);
        if (!options.server) {
            console.log('  display  ' + (options.fullscreen
                ? 'borderless fullscreen (displayMode=2) at ' + WINDOW.width + 'x' + WINDOW.height
                : WINDOW.width + 'x' + WINDOW.height + ' at ' + WINDOW.x + ',' + WINDOW.y));
        }
        console.log('  sound    ' + (options.sound ? 'on' : 'off (-nosound)'));

        const since = Date.now() - 2000;
        const othersAtLaunch = armaProcesses().length;
        child = options.server
            ? launchServer({
                world, mod: modArgument, profiles, missions: path.basename(missionDir),
                config: serverCfg, basic: basicCfg, profileName, port, home, log: serverLog
            })
            : launch({ world, mod, profiles, cfg });

        // Follow the report as the client writes it, and stamp each line with
        // the moment this run read it: the clock row weighs that against the
        // replay's own clock.
        const marks = [];
        let report = options.server ? serverLog : null;
        // A server's console log is its report, so it is read from the start.
        if (options.server) console.log('  report   ' + report);
        let offset = 0;
        let pending = '';
        const started = Date.now();
        let lastGrowth = started;
        let honourEnd = false;
        let refused = '';
        let captures = 0;
        let readyMs = null;
        const shots = [];

        while (true) {
            if (Date.now() - started > bound * 1000) {
                console.error('probe-replay: the run passed its ' + bound + ' s bound');
                break;
            }
            if (report === null) {
                const written = reports({ profiles }, since);
                if (written.length !== 0) {
                    report = written[written.length - 1].file;
                    console.log('  report   ' + report);
                } else if (child.exitCode !== null) {
                    console.error('probe-replay: the ' + (options.server ? 'server' : 'client') + ' exited before it wrote a report');
                    break;
                }
                sleep(100);
                continue;
            }
            const size = fs.statSync(report).size;
            if (size > offset) {
                lastGrowth = Date.now();
                const handle = fs.openSync(report, 'r');
                const buffer = Buffer.alloc(size - offset);
                fs.readSync(handle, buffer, 0, buffer.length, offset);
                fs.closeSync(handle);
                offset = size;
                const text = pending + buffer.toString('utf8');
                const lines = text.split(/\r?\n/);
                pending = lines.pop();
                for (const line of lines) {
                    const at = Date.now();
                    if (line.includes('<Autotest result="FAILED">')) {
                        refused = 'the ' + (options.server ? 'server' : 'client') + ' refused the mission: ' + report;
                        honourEnd = true;
                        continue;
                    }
                    if (!line.includes(MARKER)) continue;
                    marks.push({ text: line, at });
                    if (line.includes('DRPROBE|ready|')) {
                        // The load allowance is a measurement, not a guess: this
                        // line is the time from launch to the first replay frame.
                        if (readyMs === null) readyMs = at - started;
                        console.log('  load     ' + (at - started) + ' ms from launch to the ready mark');
                    }
                    const body = bodyOf(line) || '';
                    const fields = body.split('|');
                    if (options.capture && CAPTURE_MARKS.includes(fields[1]) && captures < CAPTURE_MARKS.length) {
                        const taken = capture(work, 'mark-' + fields[1]);
                        captures += 1;
                        if (taken !== null) shots.push(taken);
                        console.log('  capture  ' + (taken === null ? 'absent' : taken));
                    }
                    if (fields[1] === 'end' || fields[1] === 'safety') honourEnd = true;
                }
                if (honourEnd) break;
            } else if (child.exitCode !== null) {
                // The launcher has gone, so no later marker can arrive. The
                // report is read whole below, which weighs what it holds.
                break;
            } else if (Date.now() - lastGrowth > 180000) {
                // The report has not grown for three minutes and no end marker
                // arrived: a replay that has wedged is reported, not waited on.
                refused = 'the report stopped growing with no end marker: ' + report;
                break;
            }
            sleep(50);
        }

        const reportText = report === null ? '' : fs.readFileSync(report, 'utf8');
        const record = report === null ? parseLines([]) : parseReport(reportText);
        const driftResult = options.drift === null ? undefined : driftJudgement(reportText, options);
        const result = judge(record, {
            driftResult,
            fallback: options.fallback, runtime: plan.text, seek: options.seek,
            play: options.play, duration: durationMs,
            load: { readyMs, others: othersAtLaunch },
            openDisplay: options.openDisplay, openFor: options.openFor,
            wedge: report === null ? null : wedgeFacts(reportText),
            // A dedicated server runs no render loop, so the client's frame
            // ceiling does not describe it. The headless ceiling is stated as
            // its own row, and the client's number is left alone.
            ceiling: options.server ? HEADLESS_CEILING_MS : undefined,
            gapName: options.server ? 'headless frame gap' : undefined
        });
        let lines = '';
        if (options.fidelity && report !== null) {
            // The diff weighs the report's FID lines against the recording the
            // run played, and its rows join the verdict, so a mismatch fails the
            // run rather than being a number a person has to interpret.
            const fidelity = require('./fidelity-diff.cjs');
            const summary = fidelity.compare(fidelity.readRecording(input),
                fidelity.parseFidLines(fs.readFileSync(report, 'utf8')));
            lines = fidelity.text(summary);
            for (const row of fidelity.verdictRows(summary)) result.rows.push(row);
            result.pass = result.rows.every(row => row.ok);
            result.code = result.pass ? 0 : 4;
        }
        console.log('');
        console.log(table(result));
        if (lines !== '') {
            console.log('');
            console.log(lines);
        }
        if (shots.length !== 0) console.log('  captures ' + shots.join(' '));

        const stopped = options.server ? stopServer(child, profiles) : stopClient(child);
        child = null;
        console.log('  wall     ' + (Date.now() - started) + ' ms from launch to exit'
            + (record.seeked === null ? '' : ' (the window began at ' + Math.round(record.seeked.replayMs) + ' ms)'));
        if (!stopped) {
            console.error('probe-replay: a ' + (options.server ? 'server' : 'client') + ' process outlived the run');
        }
        if (refused !== '') {
            console.error('probe-replay: ' + refused);
            return outcome(4);
        }
        if (report === null) return outcome(4);
        if (!honourEnd) return outcome(4);
        return outcome(result.code);
    } catch (error) {
        const kind = error instanceof Missing ? 3 : 4;
        console.error('probe-replay: ' + error.message);
        return kind;
    } finally {
        if (child !== null) {
            if (options.server) stopServer(child, profiles);
            else stopClient(child);
        }
        for (const path of staged) {
            try {
                fs.rmSync(path, { recursive: true, force: true });
            } catch {
                // The outcome already stated the directory.
            }
        }
    }
}

if (require.main === module) {
    process.exitCode = main(process.argv);
}

module.exports = {
    parseLines, parseText, parseReport, judge, bodyOf, clockOf, maxGap, gapSplit, fallbackClasses,
    boundFor, probeCopy, probeInit, parseArguments, settingOf, seekOf, millisecondsOf,
    portOf, serverConfig, serverBasicConfig, freePort, nextFreePort, fidDifference, pairRow,
    driftOf, driftReadings, driftJudgement, DRIFT_FLOOR, DRIFT_HOLD, DRIFT_WINDOW,
    wedgeFacts,
    seekOk, seekMeasured, seekExpected,
    runtimePlan, checkoutRevision, archiveRevision,
    FRAME_CEILING_MS, CLOCK_SHARE, LOAD_ALLOWANCE, RUN_SLACK, DEFAULT_TIMEOUT
};
