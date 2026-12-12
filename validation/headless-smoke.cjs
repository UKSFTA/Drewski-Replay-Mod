'use strict';
// Local gate: "does headless playback still work" as one command. It runs the
// play case on a converted replay and the determinism pair case on the same
// surface, and prints one line per assertion.
//
// CI cannot run Arma, so this gate is run by hand where the dedicated server
// install exists. Nothing here needs a client, Proton or a display.
//
// Usage: node validation/headless-smoke.cjs [--play <pbo>] [--pair <pbo>]
//                                           [--mod <folder>] [--timeout <s>]
// Exit 0 every assertion held, 1 one did not, 2 an input the run cannot read.

const fs = require('node:fs');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const REPO = path.join(__dirname, '..');
const PROBE = path.join(__dirname, 'probe-replay.cjs');
// The 23 s micro replay is the surface both cases use by default: vanilla, two
// chunks, one walker, one car and one shot, and short enough to run as a gate.
const MICRO = '/home/matt/.omo/evidence/task-88-micro/replays/'
    + '2026-12-12_14-48-25Z_MicroBeach_S01_b6d06069c5ba.Altis.pbo';

function optionsOf(argv) {
    const options = { play: MICRO, pair: MICRO, mod: '', timeout: 600 };
    for (let index = 0; index < argv.length; index += 1) {
        const argument = argv[index];
        if (argument === '--play') options.play = argv[index += 1] || '';
        else if (argument === '--pair') options.pair = argv[index += 1] || '';
        else if (argument === '--mod') options.mod = argv[index += 1] || '';
        else if (argument === '--timeout') options.timeout = Number(argv[index += 1]);
        else if (argument.startsWith('--')) throw new Error('unknown option `' + argument + '`');
    }
    return options;
}

let failures = 0;
function check(what, ok, detail) {
    console.log('  ' + what.padEnd(46) + '  ' + (ok ? 'ok' : 'FAIL') + (detail === undefined ? '' : '  ' + detail));
    if (!ok) failures += 1;
}

function run(label, argumentsList) {
    const started = Date.now();
    const result = spawnSync(process.execPath, [PROBE].concat(argumentsList), {
        encoding: 'utf8',
        maxBuffer: 64 * 1024 * 1024
    });
    const text = (result.stdout || '') + (result.stderr || '');
    console.log('');
    console.log(label + '  ' + Math.round((Date.now() - started) / 1000) + ' s, exit ' + result.status);
    return { status: result.status, text };
}

function main(argv) {
    let options;
    try {
        options = optionsOf(argv);
    } catch (error) {
        console.error('headless-smoke: ' + error.message);
        return 2;
    }
    for (const file of [options.play, options.pair]) {
        if (!fs.existsSync(file)) {
            console.error('headless-smoke: no file at ' + file
                + '; state --play and --pair with replays this machine holds');
            return 2;
        }
    }
    const mod = options.mod === '' ? [] : ['--mod', options.mod];
    const shared = ['--server', '--runtime', 'checkout', '--timeout', String(options.timeout)].concat(mod);

    const play = run('play', ['--play', options.play].concat(shared));
    check('play: the command passed', play.status === 0, 'exit ' + play.status);
    check('play: the verdict reads pass', /^\s+verdict\s+pass$/m.test(play.text));
    check('play: the playback row held', /^\s+playback\s+.*\sok$/m.test(play.text),
        (play.text.match(/^\s+playback\s+.*$/m) || [''])[0].trim());
    const playEnd = (play.text.match(/^\s+replay end\s+.*$/m) || [''])[0].trim();
    check('play: the end marker landed on the duration', playEnd !== '' && /ok$/.test(playEnd), playEnd);

    const pair = run('pair', ['--pair', options.pair].concat(shared));
    check('pair: the command passed', pair.status === 0, 'exit ' + pair.status);
    check('pair: the pair row held', /^\s+pair\s+.*\sok$/m.test(pair.text),
        (pair.text.match(/^\s+pair\s+.*$/m) || [''])[0].trim());
    check('pair: the two runs sampled the same values', /\d+ samples, identical/.test(pair.text));

    console.log('');
    if (failures === 0) {
        console.log('headless smoke: every assertion held');
        return 0;
    }
    console.log('headless smoke: ' + failures + ' assertion(s) failed');
    return 1;
}

if (require.main === module) {
    process.exitCode = main(process.argv.slice(2));
}

module.exports = { optionsOf };
