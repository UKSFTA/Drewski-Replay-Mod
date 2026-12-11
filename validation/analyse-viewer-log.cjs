'use strict';
// Summarise the diagnostic lines a playback session writes to the RPT, so
// playback cost is measured from the log instead of judged by eye.
// Usage: node validation/analyse-viewer-log.cjs <rpt>

const fs = require('node:fs');

const TIMING = /Drewski Replay Mod timing t=(-?\d+(?:\.\d+)?) max ms \[([^\]]*)\]=(\[[^\]]*\])/;
const ANIMATION = /Drewski Replay Mod animation t=(-?\d+(?:\.\d+)?) \[([^\]]*)\]=(\[[^\]]*\])/;
const VIEWER = /Drewski Replay Mod viewer (.*)$/;
const TAGGED = /\b(DREWSKI_[A-Z0-9_]+)\|/;
const NUMBER = /-?\d+(?:\.\d+)?/g;

function numbers(text) {
    const body = text.slice(1, -1).trim();
    if (body === '') return [];
    const parts = body.split(',');
    if (!parts.every(part => /^\s*-?\d+(?:\.\d+)?\s*$/.test(part))) return null;
    return parts.map(part => Number(part));
}

function labels(text) {
    return text.split(',').map(label => label.trim()).filter(label => label !== '');
}

function fields(text) {
    const found = {};
    for (const match of text.matchAll(/([A-Za-z][A-Za-z0-9_]*)=(?:[^=,\s]+)/g)) {
        const [pair] = match;
        const at = pair.indexOf('=');
        const key = pair.slice(0, at);
        const raw = pair.slice(at + 1);
        const value = raw.match(NUMBER);
        if (value) found[key] = Number(value[0]);
    }
    return found;
}

function percent(values, share) {
    if (values.length === 0) return null;
    const sorted = values.slice().sort((a, b) => a - b);
    const rank = Math.ceil((share / 100) * sorted.length);
    return sorted[Math.max(0, rank - 1)];
}

// One pass over the log. A line that starts a known record but does not parse
// is counted as skipped, never thrown.
function parse(text) {
    const result = {
        lines: 0,
        skipped: 0,
        timing: [],
        viewer: [],
        animations: [],
        tagged: new Map()
    };
    for (const line of text.split(/\r?\n/)) {
        result.lines++;
        const timing = line.match(TIMING);
        if (timing) {
            const names = labels(timing[2]);
            const values = numbers(timing[3]);
            if (values === null || values.length !== names.length) {
                result.skipped++;
            } else {
                const sample = { t: Number(timing[1]), max: {} };
                names.forEach((name, index) => { sample.max[name] = values[index]; });
                result.timing.push(sample);
            }
            continue;
        }
        const animation = line.match(ANIMATION);
        if (animation) {
            const names = labels(animation[2]);
            const values = numbers(animation[3]);
            if (values === null || values.length !== names.length) {
                result.skipped++;
            } else {
                const sample = { t: Number(animation[1]) };
                names.forEach((name, index) => { sample[name] = values[index]; });
                result.animations.push(sample);
            }
            continue;
        }
        const viewer = line.match(VIEWER);
        if (viewer) {
            const sample = fields(viewer[1]);
            if (Object.keys(sample).length === 0) result.skipped++;
            else result.viewer.push(sample);
            continue;
        }
        const tagged = line.match(TAGGED);
        if (tagged) {
            const tag = tagged[1];
            result.tagged.set(tag, (result.tagged.get(tag) || 0) + 1);
        }
    }
    return result;
}

function show(value) {
    if (value === null || value === undefined) return 'n/a';
    return String(Math.round(value * 100) / 100);
}

function summarise(result) {
    const out = [];
    out.push('Viewer log summary');
    out.push('  timing samples: ' + result.timing.length);
    out.push('  viewer samples: ' + result.viewer.length);
    out.push('  animation samples: ' + result.animations.length);
    out.push('  lines read: ' + result.lines + ', skipped: ' + result.skipped);

    const names = new Set();
    for (const sample of result.timing) Object.keys(sample.max).forEach(name => names.add(name));
    if (names.size > 0) {
        out.push('  peaks per phase (ms):');
        for (const name of names) {
            const values = result.timing
                .filter(sample => name in sample.max)
                .map(sample => sample.max[name]);
            out.push('    ' + name + ': max ' + show(Math.max(...values)) + ', p95 ' + show(percent(values, 95)));
        }
    }

    const fps = result.viewer.filter(sample => 'fps' in sample).map(sample => sample.fps);
    if (fps.length > 0) {
        out.push('  lowest fps: ' + show(Math.min(...fps)) + ', highest fps: ' + show(Math.max(...fps)));
    }

    const range = result.viewer.filter(sample => 'rangeM' in sample).map(sample => sample.rangeM);
    if (range.length > 0) {
        out.push('  range m: lowest ' + show(Math.min(...range)) + ', highest ' + show(Math.max(...range)));
    }

    const pitch = result.viewer.filter(sample => 'pitchDrawPeakMs' in sample).map(sample => sample.pitchDrawPeakMs);
    if (pitch.length > 0) {
        out.push('  pitch draw peak ms: max ' + show(Math.max(...pitch)) + ', p95 ' + show(percent(pitch, 95)));
    }

    const active = result.viewer.filter(sample => 'active' in sample).map(sample => sample.active);
    if (active.length > 0) {
        out.push('  actors active: lowest ' + show(Math.min(...active)) + ', highest ' + show(Math.max(...active)));
    }

    out.push('  DREWSKI lines: ' + (result.tagged.size === 0 ? 'none' : ''));
    for (const tag of [...result.tagged.keys()].sort()) {
        out.push('    ' + tag + ' ' + result.tagged.get(tag));
    }
    return out.join('\n');
}

function main(argv) {
    const file = argv[2];
    if (!file) {
        process.stderr.write('Usage: node validation/analyse-viewer-log.cjs <rpt>\n');
        return 2;
    }
    let text;
    try {
        text = fs.readFileSync(file, 'utf8');
    } catch {
        process.stderr.write('Cannot read the log: ' + file + '\n');
        return 2;
    }
    const result = parse(text);
    if (result.timing.length === 0) {
        process.stdout.write('No timing lines in ' + file + '\n');
        return 3;
    }
    process.stdout.write(summarise(result) + '\n');
    return 0;
}

if (require.main === module) {
    process.exitCode = main(process.argv);
}

module.exports = { parse, summarise };
