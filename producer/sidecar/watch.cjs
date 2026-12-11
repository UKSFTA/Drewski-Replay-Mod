'use strict';
// Watches the shared server log and publishes replay PBOs into an exports
// folder. One line per decision: seen, skipped, converted, failed.
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const crypto = require('node:crypto');
const {spawnSync} = require('node:child_process');

// The converter accepts these extensions and rejects anything else.
const ACCEPTED = ['.rpt', '.rpt.gz', '.aar.gz', '.brl', '.pbo'];
const END_ROW = /BAR1\|\[\d+,\[""end""/;
const HEALTH_END = /BELLUM_RECORDER_HEALTH\|END/;
// The pair the converter applies when a session did not finish: the last
// heartbeat row, and a data row within ReplayConverter.HealthSlackMs of it.
const HEARTBEAT = /BELLUM_RECORDER_HEALTH\|(\d+)\|/;
const DATA_ROW = /BAR1\|\[\d+,\[""?(?:entity|p|rm|rs|gone|killed|respawn)""?,(\d+)/;
const HEALTH_SLACK_MS = 15000;

function stamp() {
    return new Date().toISOString().replace(/\.\d+Z$/, 'Z');
}
function log(message) {
    console.log(stamp() + ' watch: ' + message);
}
function digest(file) {
    return crypto.createHash('sha256').update(fs.readFileSync(file)).digest('hex');
}
function accepted(file) {
    const name = file.toLowerCase();
    return ACCEPTED.some(extension=>name.endsWith(extension));
}
function sleep(ms) {
    Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, ms);
}

// Same no-overwrite contract as scripts/mission-files.cjs: a hard link refuses
// an existing destination, and an exclusive copy covers a cross-device publish.
function publish(source, destination) {
    if (fs.existsSync(destination)) {
        if (fs.statSync(destination).isFile() && digest(source) === digest(destination)) return 'identical';
        throw new Error('A different file already exists: ' + destination);
    }
    try {
        fs.linkSync(source, destination);
        fs.unlinkSync(source);
        return 'linked';
    } catch (error) {
        if (error.code !== 'EXDEV' && error.code !== 'EPERM') throw error;
        fs.copyFileSync(source, destination, fs.constants.COPYFILE_EXCL);
        return 'copied';
    }
}

function loadState(file) {
    if (!fs.existsSync(file)) return {version:1, logs:{}};
    const state = JSON.parse(fs.readFileSync(file, 'utf8'));
    if (!state.logs) state.logs = {};
    return state;
}
function saveState(file, state) {
    fs.mkdirSync(path.dirname(file), {recursive:true});
    const partial = file + '.tmp';
    fs.writeFileSync(partial, JSON.stringify(state, null, 2) + '\n');
    fs.renameSync(partial, file);
}

function findTool(explicit) {
    if (explicit) return explicit;
    const candidates = [
        path.join(__dirname, '..', 'cli', 'bin', 'linux-x64', 'drewski-replay'),
        path.join(__dirname, '..', 'cli', 'bin', 'Release', 'net10.0', 'drewski-replay')
    ];
    for (const candidate of candidates) if (fs.existsSync(candidate)) return candidate;
    for (const directory of (process.env.PATH || '').split(path.delimiter)) {
        if (!directory) continue;
        const candidate = path.join(directory, 'drewski-replay');
        if (fs.existsSync(candidate)) return candidate;
    }
    return null;
}

// Reads the whole log, as the converter does, and reports the markers the
// cut-off rule needs. The stability window runs first, so a log that is still
// being written is never scanned here.
function scanLog(file) {
    const scan = {end:false, closing:false, heartbeat:false, stamp:0, data:0};
    for (const line of fs.readFileSync(file, 'utf8').split('\n')) {
        if (line.includes('BAR1|[')) {
            if (END_ROW.test(line)) scan.end = true;
            const row = DATA_ROW.exec(line);
            if (row) {
                const at = Number(row[1]);
                if (at > scan.data) scan.data = at;
            }
        }
        if (!scan.closing && HEALTH_END.test(line)) scan.closing = true;
        if (line.includes('BELLUM_RECORDER_HEALTH|')) {
            const beat = HEARTBEAT.exec(line);
            if (beat) {
                const ms = Number(beat[1]);
                if (Number.isFinite(ms) && ms >= 0) { scan.heartbeat = true; scan.stamp = ms; }
            }
        }
    }
    return scan;
}

// Recording time as HH:MM:SS, the form the converter's selection message uses.
function clock(ms) {
    const total = Math.floor(ms / 1000);
    const pad = value => String(value).padStart(2, '0');
    return pad(Math.floor(total / 3600)) + ':' + pad(Math.floor(total / 60) % 60) + ':' + pad(total % 60);
}

// The run folder stays alive until the caller has published its files.
function convert(tool, options, logPath) {
    const run = path.join(options.work, 'run-' + Date.now().toString(36) + '-' + crypto.randomBytes(4).toString('hex'));
    fs.mkdirSync(run, {recursive:true});
    const clean = () => { try { fs.rmSync(run, {recursive:true, force:true}); } catch { /* best effort */ } };
    const result = spawnSync(tool, ['convert', '--input', logPath, '--out', run, '--game', options.game], {encoding:'utf8'});
    if (result.error) { clean(); return {error:result.error.message}; }
    if (result.status !== 0) {
        const line = ((result.stderr || '') + (result.stdout || '')).trim().split('\n').filter(Boolean).pop();
        clean();
        return {error:'conversion exited ' + result.status + (line ? ': ' + line : '')};
    }
    const files = fs.readdirSync(run).filter(name=>name.endsWith('.pbo')).map(name=>path.join(run, name));
    return {run, files, clean};
}

// One pass over one log. Returns 'converted', 'skipped', 'waiting' or 'failed'.
function inspect(options, state, logPath) {
    const entry = state.logs[logPath] || {offset:0, published:[], failedSize:null};
    state.logs[logPath] = entry;
    let size;
    try { size = fs.statSync(logPath).size; }
    catch (error) { log('failed missing log ' + logPath + ' (' + error.code + ')'); return 'failed'; }

    if (size < entry.offset) {
        log('seen log truncated or rotated, resetting offset for ' + logPath);
        entry.offset = 0;
        entry.failedSize = null;
    }
    if (!accepted(logPath)) {
        log('failed unsupported extension, the converter needs ' + ACCEPTED.join(', ') + ': ' + logPath);
        return 'failed';
    }
    if (entry.failedSize === size) {
        log('skipped already failed at ' + size + ' bytes: ' + logPath);
        return 'failed';
    }
    if (size === entry.offset && entry.published.length) {
        // A restart on a finished log: the offset is at the end and the PBO is
        // already published, so there is nothing to convert.
        log('skipped already converted (' + entry.published.length + ' published): ' + logPath);
        return 'skipped';
    }
    const age = Date.now() - fs.statSync(logPath).mtimeMs;
    if (age < options.stableMs) {
        log('seen ' + logPath + ' waiting for stability (' + age + ' ms of ' + options.stableMs + ')');
        return 'waiting';
    }
    // A finished round carries the end row and the closing health marker. A log
    // that a server stop cut off carries a heartbeat with data behind it
    // instead: the converter reads the same pair and marks the receipt
    // truncated. The stability window above runs first in both cases.
    const scan = scanLog(logPath);
    const finished = scan.end && scan.closing;
    const live = scan.heartbeat && scan.data >= scan.stamp - HEALTH_SLACK_MS;
    if (!finished && !live) {
        if (scan.heartbeat) {
            log('seen ' + logPath + ' at ' + size + ' bytes, last heartbeat at ' + clock(scan.stamp)
                + ' has no data in the ' + (HEALTH_SLACK_MS / 1000) + ' seconds before it');
        } else {
            log('seen ' + logPath + ' at ' + size + ' bytes, no end marker yet');
        }
        return 'waiting';
    }
    // A cut-off round is named in the conversion line, so the decision reads
    // without opening the receipt.
    const cutOff = finished ? '' : 'cut off at ' + clock(scan.stamp) + ', ';





    const result = convert(options.tool, options, logPath);
    if (result.error) {
        log('failed ' + path.basename(logPath) + ': ' + result.error);
        entry.failedSize = size;
        return 'failed';
    }
    let published = 0;
    let skipped = 0;
    try {
    if (!result.files.length) {
        log('failed ' + path.basename(logPath) + ': the converter wrote no PBO');
        entry.failedSize = size;
        saveState(options.state, state);
        return 'failed';
    }
    for (const file of result.files) {
        const hash = digest(file);
        if (entry.published.includes(hash)) {
            log('skipped ' + path.basename(file) + ' already published (' + hash.slice(0, 12) + ')');
            skipped++;
            continue;
        }
        const name = path.basename(file);
        try {
            const method = publish(file, path.join(options.exports, name));
            const receipt = file + '.json';
            let receiptMethod = 'absent';
            if (fs.existsSync(receipt)) receiptMethod = publish(receipt, path.join(options.exports, name + '.json'));
            entry.published.push(hash);
            entry.offset = size;
            entry.failedSize = null;
            log('converted ' + name + ' (' + cutOff + method + ', receipt ' + receiptMethod
                + ', sha256 ' + hash + ')');
            published++;
        } catch (error) {
            log('failed publish ' + name + ': ' + error.message);
            entry.failedSize = size;
            saveState(options.state, state);
            return 'failed';
        }
    }
    } finally {
        result.clean();
    }
    if (!published && skipped) {
        entry.offset = size;
        saveState(options.state, state);
        return 'skipped';
    }
    saveState(options.state, state);
    return published ? 'converted' : 'waiting';
}

function candidates(options) {
    if (options.log) return [options.log];
    if (!fs.existsSync(options.input)) return [];
    return fs.readdirSync(options.input)
        .filter(name=>name.endsWith('.rpt'))
        .sort()
        .map(name=>path.join(options.input, name));
}

function usage() {
    return [
        'Usage: node watch.cjs [--log <file>] [--exports <dir>] [--game <dir>]',
        '       node watch.cjs --input <dir> [--exports <dir>] [--game <dir>]',
        '',
        '  --log <file>        Watch one shared log, named .rpt (default /logs/server.rpt)',
        '  --input <dir>       Watch every *.rpt in a directory',
        '  --exports <dir>     Publish PBOs and receipts here (default /exports)',
        '  --game <dir>        Client installation for the bake (default /game)',
        '  --state <file>      State file (default <exports>/.drewski-sidecar-state.json)',
        '  --work <dir>        Conversion scratch folder (default the system temp)',
        '  --tool <file>       drewski-replay binary (default: beside this script, then PATH)',
        '  --interval <sec>    Poll interval in watch mode (default 10)',
        '  --stable-ms <ms>    A log must be unmodified this long (default 5000)',
        '  --once              One pass, then exit'
    ].join('\n');
}

function parse(argv) {
    const options = {
        log:'/logs/server.rpt', input:null, exports:'/exports', game:'/game', state:null, work:null,
        tool:null, interval:10, stableMs:5000, once:false, help:false
    };
    for (let i=0; i<argv.length; i++) {
        const flag = argv[i];
        const value = () => {
            if (i+1 >= argv.length) throw new Error('Missing a value for ' + flag);
            return argv[++i];
        };
        if (flag === '--log') options.log = path.resolve(value());
        else if (flag === '--input') options.input = path.resolve(value());
        else if (flag === '--exports') options.exports = path.resolve(value());
        else if (flag === '--game') options.game = path.resolve(value());
        else if (flag === '--state') options.state = path.resolve(value());
        else if (flag === '--work') options.work = path.resolve(value());
        else if (flag === '--tool') options.tool = path.resolve(value());
        else if (flag === '--interval') options.interval = Number(value());
        else if (flag === '--stable-ms') options.stableMs = Number(value());
        else if (flag === '--once') options.once = true;
        else if (flag === '--help' || flag === '-h') options.help = true;
        else throw new Error('Unknown option ' + flag);
    }
    return options;
}

function main(argv) {
    let options;
    try { options = parse(argv); }
    catch (error) { console.error(error.message); console.error(usage()); return 2; }
    if (options.help) { console.log(usage()); return 0; }
    if (options.input) options.log = null;
    if (!Number.isFinite(options.interval) || options.interval <= 0) { console.error('--interval needs seconds above zero.'); return 2; }
    if (!Number.isFinite(options.stableMs) || options.stableMs < 0) { console.error('--stable-ms needs zero or more.'); return 2; }

    options.state = options.state || path.join(options.exports, '.drewski-sidecar-state.json');
    options.work = options.work || path.join(os.tmpdir(), 'drewski-sidecar');
    options.tool = findTool(options.tool);
    if (!options.tool || !fs.existsSync(options.tool)) {
        console.error('The drewski-replay tool is missing. Run scripts/publish-cli.ps1 -Runtime linux-x64, or pass --tool.');
        return 3;
    }
    if (!fs.existsSync(options.exports)) {
        console.error('The exports folder does not exist: ' + options.exports);
        return 3;
    }
    if (options.log && !fs.existsSync(options.log)) {
        log('failed missing log ' + options.log);
        if (options.once) return 4;
    }
    fs.mkdirSync(options.work, {recursive:true});
    log('watching ' + (options.log || options.input) + ' for the recorder end marker');

    let failure = false;
    for (;;) {
        const state = loadState(options.state);
        const files = candidates(options);
        if (!files.length) log('seen no log yet in ' + options.input);
        for (const file of files) {
            let result;
            try { result = inspect(options, state, file); }
            catch (error) {
                // One bad log must not stop the watcher.
                log('failed ' + file + ': ' + error.message);
                result = 'failed';
            }
            if (result === 'failed') failure = true;
        }
        saveState(options.state, state);
        if (options.once) break;
        sleep(Math.round(options.interval * 1000));
        failure = false;
    }
    return failure ? 4 : 0;
}

if (require.main === module) {
    process.exitCode = main(process.argv.slice(2));
}
module.exports = {main, publish, parse, accepted, END_ROW, HEALTH_END};
