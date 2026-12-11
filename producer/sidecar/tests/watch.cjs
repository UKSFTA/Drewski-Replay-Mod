'use strict';
// Sidecar cases. The synthetic log and the state file are built inside this
// test's own temp folder, so every case that does not convert runs on any host.
//
// The conversion cases also need a client game folder and a recorded log:
// ARMA3_PATH names the folder (default /ext/SteamLibrary/steamapps/common/Arma 3
// on a Linux host) and SIDECAR_FIXTURE names the log (default
// producer/sidecar/tests/fixtures/server.rpt in this repository). The fixture
// is a recorded session and is not committed.
//
// node producer/sidecar/tests/watch.cjs [--fixture <log>] [--game <dir>] [--tool <file>]
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const crypto = require('node:crypto');
const {spawnSync} = require('node:child_process');
const {publish} = require('../watch.cjs');
const root = path.resolve(__dirname, '..', '..', '..');

const DEFAULT_GAME = '/ext/SteamLibrary/steamapps/common/Arma 3';
const DEFAULT_FIXTURE = path.join(root, 'producer/sidecar/tests/fixtures/server.rpt');
// Assertions in cases 8 to 12, the only ones that convert a log.
const CONVERSION_CHECKS = 28;
const END_ROW = '19:59:10 "BAR1|[169,[""end"",16394,0]]"';
const HEALTH_END = '19:59:10 "BELLUM_RECORDER_HEALTH|END|loss=[[""shutdownPartial"",0]]"';

let failures = 0;
let passed = 0;
let skipped = 0;
function check(condition, message) {
    if (condition) { passed++; return; }
    failures++;
    console.error('FAIL: ' + message);
}
function watch(args) {
    return spawnSync(process.execPath, [path.join(__dirname, '..', 'watch.cjs')].concat(args), {encoding:'utf8'});
}
function count(directory, suffix) {
    if (!fs.existsSync(directory)) return 0;
    return fs.readdirSync(directory).filter(name=>name.endsWith(suffix)).length;
}
function pboCount(directory) {
    return count(directory, '.pbo');
}
function digest(file) {
    return crypto.createHash('sha256').update(fs.readFileSync(file)).digest('hex');
}
// A finished log without a recording. The cases that use it stop before the
// converter runs, so the stub is only a file that exists and never a converter.
function syntheticLog() {
    const rows = [];
    for (let i=0; i<10; i++) rows.push('19:5' + i + ':00 "BELLUM_DELIVERY78|' + i + '|0|1|[2,""[2026,12,10,19,58,53,955]:208.67"",0,0,49.3827,0,0]"');
    rows.push(HEALTH_END, END_ROW);
    return rows.join('\n') + '\n';
}
function stubTool(area) {
    const file = path.join(area, 'stub-tool');
    fs.writeFileSync(file, '#!/usr/bin/env node\nprocess.exit(41);\n');
    fs.chmodSync(file, 0o755);
    return file;
}

// A log a SIGTERM stop leaves behind: one data row, one heartbeat, no end
// marker. The converter counts the same data rows, so the pair decides the case.
function cutOffRows(stamp, data) {
    return '19:58:53 "BAR1|[1,[""entity",' + data + ',0,0,1,[],[],false]]"\n'
        + '19:59:05 "BELLUM_RECORDER_HEALTH|' + stamp + '|queue=0|staged=0|loss=[]"\n';
}
// The recorded fixture cut at its closing markers, so it ends the way a stop
// leaves a real log: a heartbeat with data behind it and no end marker.
function cutOffFixture(source, destination) {
    const keep = [];
    for (const line of fs.readFileSync(source, 'utf8').split('\n')) {
        if (/BAR1\|\[\d+,\[""end""/.test(line) || line.includes('BELLUM_RECORDER_HEALTH|END')) break;
        keep.push(line);
    }
    fs.writeFileSync(destination, keep.join('\n') + '\n');
}

function main(argv) {
    const options = {
        fixture: process.env.SIDECAR_FIXTURE || DEFAULT_FIXTURE,
        game: process.env.ARMA3_PATH || DEFAULT_GAME,
        tool: path.join(root, 'producer/cli/bin/linux-x64/drewski-replay')
    };
    for (let i=0; i<argv.length; i++) {
        if (argv[i]==='--fixture') options.fixture = path.resolve(argv[++i]);
        else if (argv[i]==='--game') options.game = path.resolve(argv[++i]);
        else if (argv[i]==='--tool') options.tool = path.resolve(argv[++i]);
        else throw new Error('Unknown option ' + argv[i]);
    }

    const area = fs.mkdtempSync(path.join(os.tmpdir(), 'DrewskiSidecarTest-'));
    try {
        const stub = stubTool(area);
        fs.mkdirSync(path.join(area, 'logs'), {recursive:true});
        const finishedLog = path.join(area, 'logs/server.rpt');
        fs.writeFileSync(finishedLog, syntheticLog());

        // 1. A partial log produces no PBO.
        const partialLog = path.join(area, 'partial/server.rpt');
        const partialExports = path.join(area, 'partial-exports');
        fs.mkdirSync(path.dirname(partialLog), {recursive:true});
        fs.mkdirSync(partialExports, {recursive:true});
        const rows = fs.readFileSync(finishedLog, 'utf8').trim().split('\n');
        fs.writeFileSync(partialLog, rows.slice(0, rows.length - 2).join('\n') + '\n');
        const partial = watch(['--log', partialLog, '--stable-ms', '0', '--exports', partialExports,
            '--state', path.join(area, 'partial-state.json'), '--work', path.join(area, 'work'),
            '--tool', stub, '--once']);
        check(partial.status === 0, 'partial log exited ' + partial.status + ': ' + partial.stderr);
        check(/no end marker yet/.test(partial.stdout), 'partial log did not report the missing marker: ' + partial.stdout);
        check(pboCount(partialExports) === 0, 'a partial log produced a PBO');

        // 2. A log younger than the stability window is not converted.
        const unstableExports = path.join(area, 'unstable-exports');
        fs.mkdirSync(unstableExports, {recursive:true});
        const unstable = watch(['--log', finishedLog, '--stable-ms', '600000', '--exports', unstableExports,
            '--state', path.join(area, 'unstable-state.json'), '--work', path.join(area, 'work'),
            '--tool', stub, '--once']);
        check(unstable.status === 0, 'unstable log exited ' + unstable.status + ': ' + unstable.stderr);
        check(/waiting for stability/.test(unstable.stdout), 'an unstable log was converted: ' + unstable.stdout);
        check(pboCount(unstableExports) === 0, 'an unstable log produced a PBO');

        // 3. An unsupported extension is refused before conversion.
        const wrongLog = path.join(area, 'wrong/server.log');
        fs.mkdirSync(path.dirname(wrongLog), {recursive:true});
        fs.copyFileSync(finishedLog, wrongLog);
        fs.mkdirSync(path.join(area, 'wrong-exports'), {recursive:true});
        const wrong = watch(['--log', wrongLog, '--exports', path.join(area, 'wrong-exports'),
            '--state', path.join(area, 'wrong-state.json'), '--work', path.join(area, 'work'),
            '--tool', stub, '--stable-ms', '0', '--once']);
        check(wrong.status === 4, 'a .log input exited ' + wrong.status + ', expected 4');
        check(/unsupported extension/.test(wrong.stdout), 'a .log input did not name the extension: ' + wrong.stdout);

        // 4. A state entry already at the end of a finished log skips the conversion.
        const doneState = path.join(area, 'done-state.json');
        const doneExports = path.join(area, 'done-exports');
        fs.mkdirSync(doneExports, {recursive:true});
        fs.writeFileSync(doneState, JSON.stringify({version:1, logs:{
            [finishedLog]: {offset:fs.statSync(finishedLog).size, published:[digest(finishedLog)], failedSize:null}
        }}));
        const done = watch(['--log', finishedLog, '--stable-ms', '0', '--exports', doneExports,
            '--state', doneState, '--work', path.join(area, 'work'), '--tool', stub, '--once']);
        check(done.status === 0, 'a finished log exited ' + done.status + ': ' + done.stderr);
        check(/skipped already converted \(1 published\)/.test(done.stdout), 'a finished log was not skipped as converted: ' + done.stdout);
        check(pboCount(doneExports) === 0, 'a finished log was converted again');
        check(JSON.parse(fs.readFileSync(doneState, 'utf8')).logs[finishedLog].published.length === 1, 'the skip changed the published set');

        // 5. A different file at the destination is never overwritten.
        const source = path.join(area, 'publish-source.bin');
        const destination = path.join(area, 'publish-destination.bin');
        fs.writeFileSync(source, 'new content');
        fs.writeFileSync(destination, 'old content');
        let refused = false;
        try { publish(source, destination); } catch (error) { refused = /A different file already exists/.test(error.message); }
        check(refused, 'publish overwrote a different file');
        check(fs.readFileSync(destination, 'utf8') === 'old content', 'publish changed the destination content');
        fs.writeFileSync(source, 'old content');
        check(publish(source, destination) === 'identical', 'an identical file was not recognised');

        // 6. A cut-off log is left alone while it is still being written.
        const writingLog = path.join(area, 'writing/server.rpt');
        const writingExports = path.join(area, 'writing-exports');
        fs.mkdirSync(path.dirname(writingLog), {recursive:true});
        fs.mkdirSync(writingExports, {recursive:true});
        fs.writeFileSync(writingLog, cutOffRows(10784, 314));
        const writing = watch(['--log', writingLog, '--stable-ms', '600000', '--exports', writingExports,
            '--state', path.join(area, 'writing-state.json'), '--work', path.join(area, 'work'),
            '--tool', stub, '--once']);
        check(writing.status === 0, 'a cut-off log still being written exited ' + writing.status + ': ' + writing.stderr);
        check(/waiting for stability/.test(writing.stdout), 'a cut-off log was read before it was stable: ' + writing.stdout);
        check(pboCount(writingExports) === 0, 'a cut-off log still being written produced a PBO');

        // 7. A heartbeat with no data in the fifteen seconds before it is no proof of an end.
        const staleLog = path.join(area, 'stale/server.rpt');
        const staleExports = path.join(area, 'stale-exports');
        fs.mkdirSync(path.dirname(staleLog), {recursive:true});
        fs.mkdirSync(staleExports, {recursive:true});
        fs.writeFileSync(staleLog, cutOffRows(20000, 1000));
        const stale = watch(['--log', staleLog, '--stable-ms', '0', '--exports', staleExports,
            '--state', path.join(area, 'stale-state.json'), '--work', path.join(area, 'work'),
            '--tool', stub, '--once']);
        check(stale.status === 0, 'a stale-heartbeat log exited ' + stale.status + ': ' + stale.stderr);
        check(/last heartbeat at 00:00:20 has no data in the 15 seconds before it/.test(stale.stdout),
            'a stale heartbeat was not named with its reason: ' + stale.stdout);
        check(pboCount(staleExports) === 0, 'a stale heartbeat produced a PBO');

        // 6 to 8 need a real recording and a client installation.
        const missing = [];
        const animationArchive = ['Addons', 'addons'].map(name=>path.join(options.game, name, 'anims_f_data.pbo'));
        if (!animationArchive.some(file=>fs.existsSync(file))) missing.push('a client Arma 3 folder in ARMA3_PATH');
        if (!fs.existsSync(options.fixture)) missing.push('a recorded log in SIDECAR_FIXTURE');
        if (!fs.existsSync(options.tool)) missing.push('a drewski-replay tool in --tool');
        if (missing.length) {
            skipped = CONVERSION_CHECKS;
            console.log('SKIP: the conversion checks need ' + missing.join(', ') + '.');
            return 0;
        }

        const log = path.join(area, 'conversion/logs/server.rpt');
        const exportsDir = path.join(area, 'conversion/exports');
        const state = path.join(area, 'conversion/state/state.json');
        fs.mkdirSync(path.dirname(log), {recursive:true});
        fs.mkdirSync(exportsDir, {recursive:true});
        fs.copyFileSync(options.fixture, log);
        const common = ['--exports', exportsDir, '--state', state, '--work', path.join(area, 'work'),
            '--game', options.game, '--tool', options.tool, '--once'];

        // 8. A complete log publishes one PBO and one receipt.
        const first = watch(['--log', log, '--stable-ms', '0'].concat(common));
        check(first.status === 0, 'complete log exited ' + first.status + ': ' + first.stderr);
        check(/converted .*\(.*sha256 /.test(first.stdout), 'complete log did not log converted: ' + first.stdout);
        check(!/cut off/.test(first.stdout), 'a finished log was named as cut off: ' + first.stdout);
        check(pboCount(exportsDir) === 1, 'expected one PBO, found ' + pboCount(exportsDir));
        check(count(exportsDir, '.pbo.json') === 1, 'expected one receipt');
        const saved = JSON.parse(fs.readFileSync(state, 'utf8'));
        const entry = saved.logs[log];
        check(entry && entry.offset === fs.statSync(log).size, 'the state did not record the log offset');
        check(entry && entry.published.length === 1, 'the state did not record the published hash');

        // 9. A second run on the recorded offset skips the conversion by name.
        const pboName = fs.readdirSync(exportsDir).find(name=>name.endsWith('.pbo'));
        const publishedHash = digest(path.join(exportsDir, pboName));
        const second = watch(['--log', log, '--stable-ms', '0'].concat(common));
        check(second.status === 0, 'second run exited ' + second.status + ': ' + second.stderr);
        check(new RegExp('skipped already converted \\(1 published\\)').test(second.stdout),
            'second run did not log the converted skip: ' + second.stdout);
        check(pboCount(exportsDir) === 1, 'second run changed the exports folder');

        // 10. The same PBO at the destination is kept as it is.
        const duplicateLog = path.join(area, 'duplicate/server.rpt');
        const duplicateExports = path.join(area, 'duplicate-exports');
        const duplicateState = path.join(area, 'duplicate-state.json');
        fs.mkdirSync(path.dirname(duplicateLog), {recursive:true});
        fs.mkdirSync(duplicateExports, {recursive:true});
        fs.copyFileSync(options.fixture, duplicateLog);
        fs.copyFileSync(path.join(exportsDir, pboName), path.join(duplicateExports, pboName));
        fs.copyFileSync(path.join(exportsDir, pboName + '.json'), path.join(duplicateExports, pboName + '.json'));
        const duplicate = watch(['--log', duplicateLog, '--stable-ms', '0', '--exports', duplicateExports,
            '--state', duplicateState, '--work', path.join(area, 'work'),
            '--game', options.game, '--tool', options.tool, '--once']);
        check(duplicate.status === 0, 'duplicate run exited ' + duplicate.status + ': ' + duplicate.stderr);
        check(/converted .*\(identical, receipt identical, sha256 /.test(duplicate.stdout), 'a duplicate PBO was not recognised as identical: ' + duplicate.stdout);
        check(pboCount(duplicateExports) === 1, 'a duplicate PBO added a second file, found ' + pboCount(duplicateExports));
        check(count(duplicateExports, '.pbo.json') === 1, 'a duplicate PBO added a second receipt');
        check(digest(path.join(duplicateExports, pboName)) === publishedHash, 'a duplicate publish changed the PBO');
        const duplicateEntry = JSON.parse(fs.readFileSync(duplicateState, 'utf8')).logs[duplicateLog];
        check(duplicateEntry && JSON.stringify(duplicateEntry.published) === JSON.stringify([publishedHash]),
            'the duplicate state did not record exactly the published hash');
        check(duplicateEntry && duplicateEntry.offset === fs.statSync(duplicateLog).size,
            'the duplicate state did not record the log offset');

        // 11. A stable cut-off log converts from its heartbeat and is marked truncated.
        const cutLog = path.join(area, 'cutoff/server.rpt');
        const cutExports = path.join(area, 'cutoff-exports');
        const cutState = path.join(area, 'cutoff-state.json');
        fs.mkdirSync(path.dirname(cutLog), {recursive:true});
        fs.mkdirSync(cutExports, {recursive:true});
        cutOffFixture(options.fixture, cutLog);
        const cutCommon = ['--exports', cutExports, '--state', cutState, '--work', path.join(area, 'work'),
            '--game', options.game, '--tool', options.tool, '--once'];
        const cutFirst = watch(['--log', cutLog, '--stable-ms', '0'].concat(cutCommon));
        check(cutFirst.status === 0, 'cut-off log exited ' + cutFirst.status + ': ' + cutFirst.stderr);
        check(/converted .*\(cut off at 00:00:10, .*sha256 /.test(cutFirst.stdout),
            'the cut-off conversion did not name the decision: ' + cutFirst.stdout);
        check(pboCount(cutExports) === 1, 'expected one PBO from a cut-off log, found ' + pboCount(cutExports));
        const cutReceipts = fs.readdirSync(cutExports).filter(name=>name.endsWith('.pbo.json'))
            .map(name=>JSON.parse(fs.readFileSync(path.join(cutExports, name), 'utf8')));
        check(cutReceipts.length === 1, 'expected one cut-off receipt, found ' + cutReceipts.length);
        const cutReceipt = cutReceipts[0] || {};
        check(cutReceipt.truncated === true, 'the cut-off receipt is not marked truncated');
        check(cutReceipt.reason === 'no-end-marker', 'the cut-off receipt reason is ' + cutReceipt.reason);
        check(cutReceipt.endedAtMs === 10784, 'the cut-off receipt ended at ' + cutReceipt.endedAtMs);

        // 12. A restart after a truncated conversion skips by the same rule.
        const cutSaved = JSON.parse(fs.readFileSync(cutState, 'utf8')).logs[cutLog];
        check(cutSaved && cutSaved.offset === fs.statSync(cutLog).size, 'the cut-off state did not record the log offset');
        const cutSecond = watch(['--log', cutLog, '--stable-ms', '0'].concat(cutCommon));
        check(cutSecond.status === 0, 'cut-off restart exited ' + cutSecond.status + ': ' + cutSecond.stderr);
        check(/skipped already converted \(1 published\)/.test(cutSecond.stdout),
            'the cut-off restart did not log the converted skip: ' + cutSecond.stdout);
        check(pboCount(cutExports) === 1, 'the cut-off restart published a second PBO');
        return 0;
    } finally {
        if (path.dirname(area) !== path.resolve(os.tmpdir()) || !/^DrewskiSidecarTest-[\w-]+$/.test(path.basename(area))) throw new Error('Unexpected scratch path');
        fs.rmSync(area, {recursive:true, force:true});
    }
}

try {
    const code = main(process.argv.slice(2));
    if (!failures && passed) {
        console.log('PASS: ' + passed + ' sidecar checks, including the .rpt requirement, the cut-off path and the duplicate guard'
            + (skipped ? ', ' + skipped + ' conversion checks skipped' : '') + '.');
    }
    if (failures) {
        console.error('FAILED: ' + failures + ' of ' + (passed + failures) + ' sidecar checks');
        process.exitCode = 1;
    } else {
        process.exitCode = code;
    }
} catch (error) {
    console.error('FAIL: ' + error.message);
    process.exitCode = 1;
}
