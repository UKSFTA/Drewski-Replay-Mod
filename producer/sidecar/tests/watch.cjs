'use strict';
// Sidecar cases. The fixture is a recorded server log supplied with --fixture;
// nothing here is committed. Conversion needs a client game directory because
// the bake reads the client animation archive.
//
// node producer/sidecar/tests/watch.cjs [--fixture <log>] [--game <dir>] [--tool <file>]
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const {spawnSync} = require('node:child_process');
const {publish} = require('../watch.cjs');
const root = path.resolve(__dirname, '..', '..', '..');

const DEFAULT_FIXTURE = '/home/matt/.omo/evidence/task-17-drewski-replay-linux-hemtt/task17-server.rpt';
const DEFAULT_GAME = '/ext/SteamLibrary/steamapps/common/Arma 3';

let failures = 0;
let passed = 0;
function check(condition, message) {
    if (condition) { passed++; return; }
    failures++;
    console.error('FAIL: ' + message);
}
function watch(args) {
    return spawnSync(process.execPath, [path.join(__dirname, '..', 'watch.cjs')].concat(args), {encoding:'utf8'});
}
function pboCount(directory) {
    if (!fs.existsSync(directory)) return 0;
    return fs.readdirSync(directory).filter(name=>name.endsWith('.pbo')).length;
}

function main(argv) {
    const options = {fixture:DEFAULT_FIXTURE, game:DEFAULT_GAME, tool:path.join(root, 'producer/cli/bin/linux-x64/drewski-replay')};
    for (let i=0; i<argv.length; i++) {
        if (argv[i]==='--fixture') options.fixture = path.resolve(argv[++i]);
        else if (argv[i]==='--game') options.game = path.resolve(argv[++i]);
        else if (argv[i]==='--tool') options.tool = path.resolve(argv[++i]);
        else throw new Error('Unknown option ' + argv[i]);
    }
    if (!fs.existsSync(options.fixture)) {
        console.log('SKIP: no recorded log at ' + options.fixture + '. Pass --fixture <log>.');
        return 0;
    }
    if (!fs.existsSync(path.join(options.game, 'Addons', 'anims_f_data.pbo')) && !fs.existsSync(path.join(options.game, 'addons', 'anims_f_data.pbo'))) {
        console.log('SKIP: no client animation archive under ' + options.game + '. Pass --game <client>.');
        return 0;
    }
    if (!fs.existsSync(options.tool)) {
        console.log('SKIP: no drewski-replay tool at ' + options.tool + '. Pass --tool <file>.');
        return 0;
    }

    const area = fs.mkdtempSync(path.join(os.tmpdir(), 'DrewskiSidecarTest-'));
    try {
        const log = path.join(area, 'logs/server.rpt');
        const exportsDir = path.join(area, 'exports');
        const state = path.join(area, 'state/state.json');
        fs.mkdirSync(path.dirname(log), {recursive:true});
        fs.mkdirSync(exportsDir, {recursive:true});
        fs.copyFileSync(options.fixture, log);
        const common = ['--exports', exportsDir, '--state', state, '--work', path.join(area, 'work'),
            '--game', options.game, '--tool', options.tool, '--once'];

        // 1. A complete log publishes one PBO and one receipt.
        const first = watch(['--log', log, '--stable-ms', '0'].concat(common));
        check(first.status === 0, 'complete log exited ' + first.status + ': ' + first.stderr);
        check(/converted /.test(first.stdout), 'complete log did not log converted: ' + first.stdout);
        check(pboCount(exportsDir) === 1, 'expected one PBO, found ' + pboCount(exportsDir));
        check(fs.readdirSync(exportsDir).filter(name=>name.endsWith('.pbo.json')).length === 1, 'expected one receipt');
        const saved = JSON.parse(fs.readFileSync(state, 'utf8'));
        const entry = saved.logs[log];
        check(entry && entry.offset === fs.statSync(log).size, 'the state did not record the log offset');
        check(entry && entry.published.length === 1, 'the state did not record the published hash');

        // 2. A second run skips without publishing.
        const second = watch(['--log', log, '--stable-ms', '0'].concat(common));
        check(second.status === 0, 'second run exited ' + second.status + ': ' + second.stderr);
        check(/skipped|no end marker/.test(second.stdout), 'second run logged neither skipped nor waiting: ' + second.stdout);
        check(pboCount(exportsDir) === 1, 'second run changed the exports folder');

        // 3. A partial log produces no PBO.
        const partialLog = path.join(area, 'partial/server.rpt');
        const partialExports = path.join(area, 'partial-exports');
        fs.mkdirSync(path.dirname(partialLog), {recursive:true});
        fs.mkdirSync(partialExports, {recursive:true});
        const lines = fs.readFileSync(options.fixture, 'utf8').split('\n');
        const endAt = lines.findIndex(line=>/BAR1\|\[\d+,\[""end""/.test(line));
        check(endAt > 10, 'the fixture has no end row to cut at');
        fs.writeFileSync(partialLog, lines.slice(0, endAt - 3).join('\n') + '\n');
        const partial = watch(['--log', partialLog, '--stable-ms', '0', '--exports', partialExports,
            '--state', path.join(area, 'partial-state.json'), '--work', path.join(area, 'work'),
            '--game', options.game, '--tool', options.tool, '--once']);
        check(partial.status === 0, 'partial log exited ' + partial.status + ': ' + partial.stderr);
        check(/no end marker/.test(partial.stdout), 'partial log did not report the missing marker: ' + partial.stdout);
        check(pboCount(partialExports) === 0, 'a partial log produced a PBO');

        // 4. A log younger than the stability window is not converted.
        const unstableExports = path.join(area, 'unstable-exports');
        fs.mkdirSync(unstableExports, {recursive:true});
        const unstable = watch(['--log', log, '--stable-ms', '600000', '--exports', unstableExports,
            '--state', path.join(area, 'unstable-state.json'), '--work', path.join(area, 'work'),
            '--game', options.game, '--tool', options.tool, '--once']);
        check(unstable.status === 0, 'unstable log exited ' + unstable.status + ': ' + unstable.stderr);
        check(/waiting for stability/.test(unstable.stdout), 'an unstable log was converted: ' + unstable.stdout);
        check(pboCount(unstableExports) === 0, 'an unstable log produced a PBO');

        // 5. An unsupported extension is refused before conversion.
        const wrongLog = path.join(area, 'wrong/server.log');
        fs.mkdirSync(path.dirname(wrongLog), {recursive:true});
        fs.copyFileSync(options.fixture, wrongLog);
        fs.mkdirSync(path.join(area, 'wrong-exports'), {recursive:true});
        const wrong = watch(['--log', wrongLog, '--exports', path.join(area, 'wrong-exports'),
            '--state', path.join(area, 'wrong-state.json'), '--work', path.join(area, 'work'),
            '--game', options.game, '--tool', options.tool, '--stable-ms', '0', '--once']);
        check(wrong.status === 4, 'a .log input exited ' + wrong.status + ', expected 4');
        check(/unsupported extension/.test(wrong.stdout), 'a .log input did not name the extension: ' + wrong.stdout);

        // 6. A different file at the destination is never overwritten.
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

        // 7. The same log under another path re-publishes nothing.
        const duplicateLog = path.join(area, 'duplicate/server.rpt');
        const duplicateExports = path.join(area, 'duplicate-exports');
        fs.mkdirSync(path.dirname(duplicateLog), {recursive:true});
        fs.mkdirSync(duplicateExports, {recursive:true});
        fs.copyFileSync(options.fixture, duplicateLog);
        fs.copyFileSync(path.join(exportsDir, fs.readdirSync(exportsDir).find(name=>name.endsWith('.pbo'))),
            path.join(area, 'existing.pbo'));
        const firstPbo = fs.readdirSync(exportsDir).find(name=>name.endsWith('.pbo'));
        fs.copyFileSync(path.join(exportsDir, firstPbo), path.join(duplicateExports, firstPbo));
        const duplicate = watch(['--log', duplicateLog, '--stable-ms', '0', '--exports', duplicateExports,
            '--state', path.join(area, 'duplicate-state.json'), '--work', path.join(area, 'work'),
            '--game', options.game, '--tool', options.tool, '--once']);
        check(duplicate.status === 0, 'duplicate run exited ' + duplicate.status + ': ' + duplicate.stderr);
        check(/identical|skipped/.test(duplicate.stdout), 'a duplicate PBO was not recognised: ' + duplicate.stdout);
        check(pboCount(duplicateExports) === 1, 'a duplicate PBO added a second file');
        return 0;
    } finally {
        if (path.dirname(area) !== path.resolve(os.tmpdir()) || !/^DrewskiSidecarTest-[\w-]+$/.test(path.basename(area))) throw new Error('Unexpected scratch path');
        fs.rmSync(area, {recursive:true, force:true});
    }
}

try {
    const code = main(process.argv.slice(2));
    if (!failures && passed) console.log('PASS: ' + passed + ' sidecar checks, including the .rpt requirement and the duplicate guard.');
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
