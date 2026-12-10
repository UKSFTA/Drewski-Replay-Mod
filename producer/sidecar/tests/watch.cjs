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
// Assertions in cases 6 to 8, the only ones that convert a log.
const CONVERSION_CHECKS = 16;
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

        // 6. A complete log publishes one PBO and one receipt.
        const first = watch(['--log', log, '--stable-ms', '0'].concat(common));
        check(first.status === 0, 'complete log exited ' + first.status + ': ' + first.stderr);
        check(/converted .*\(.*sha256 /.test(first.stdout), 'complete log did not log converted: ' + first.stdout);
        check(pboCount(exportsDir) === 1, 'expected one PBO, found ' + pboCount(exportsDir));
        check(count(exportsDir, '.pbo.json') === 1, 'expected one receipt');
        const saved = JSON.parse(fs.readFileSync(state, 'utf8'));
        const entry = saved.logs[log];
        check(entry && entry.offset === fs.statSync(log).size, 'the state did not record the log offset');
        check(entry && entry.published.length === 1, 'the state did not record the published hash');

        // 7. A second run on the recorded offset skips the conversion by name.
        const pboName = fs.readdirSync(exportsDir).find(name=>name.endsWith('.pbo'));
        const publishedHash = digest(path.join(exportsDir, pboName));
        const second = watch(['--log', log, '--stable-ms', '0'].concat(common));
        check(second.status === 0, 'second run exited ' + second.status + ': ' + second.stderr);
        check(new RegExp('skipped already converted \\(1 published\\)').test(second.stdout),
            'second run did not log the converted skip: ' + second.stdout);
        check(pboCount(exportsDir) === 1, 'second run changed the exports folder');

        // 8. The same PBO at the destination is kept as it is.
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
        return 0;
    } finally {
        if (path.dirname(area) !== path.resolve(os.tmpdir()) || !/^DrewskiSidecarTest-[\w-]+$/.test(path.basename(area))) throw new Error('Unexpected scratch path');
        fs.rmSync(area, {recursive:true, force:true});
    }
}

try {
    const code = main(process.argv.slice(2));
    if (!failures && passed) {
        console.log('PASS: ' + passed + ' sidecar checks, including the .rpt requirement and the duplicate guard'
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
