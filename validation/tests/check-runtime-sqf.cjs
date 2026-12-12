'use strict';
// Checks the runtime SQF gate without a game and without HEMTT: a recorded
// compiler output drives the parser and the allowlist, and a child process
// with an empty PATH proves the missing-tool exit code.
// Usage: node validation/tests/check-runtime-sqf.cjs

const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const gate = require('../check-runtime-sqf.cjs');

const script = path.join(__dirname, '..', 'check-runtime-sqf.cjs');
const folder = fs.mkdtempSync(path.join(os.tmpdir(), 'runtime-sqf-'));
const CRATE = '\u250c\u2500';

function block(severity, code, message, file, line) {
    const lines = [severity + '[' + code + ']: ' + message];
    if (file && line) lines.push('  ' + CRATE + ' addons/zz_runtime_check/' + file + ':' + line + ':19');
    if (file && !line) lines.push('  ' + CRATE + ' addons/zz_runtime_check/' + file);
    lines.push('  \u2502', '  = note: context that the parser must skip', '');
    return lines.join('\n');
}

const SOURCES = new Map([
    ['read117.sqf', 'producer/runtime/replay/read117.sqf'],
    ['warmup.sqf', 'producer/runtime/replay/warmup.sqf'],
    ['bootstrap.sqf', 'producer/runtime/replay/bootstrap.sqf'],
    ['init.sqf', 'producer/runtime/init.sqf'],
]);

const RECORDED = [
    block('help', 'L-S48', 'code can be replaced', 'bootstrap.sqf', 90),
    block('warning', 'L-S05', 'assignment to if can be replaced with select', 'bootstrap.sqf', 164),
    block('warning', 'L-S29', 'Undefined Function: drm362_fnc_expandtracks', 'init.sqf', 74),
    'warning[FNL]: File `/addons/zz_runtime_check/read117.sqf` is missing a newline at the end',
    ' = help: Run `hemtt utils fnl` to insert newlines at the end of files',
    '',
    block('error', 'SPE2', 'SQF Syntax could not be parsed', 'read117.sqf', 5),
    'Error: HEMTT exited with status: exit status: 1',
    '',
].join('\n');

const EXPECTED = { findings: [
    { code: 'L-S29', file: 'producer/runtime/init.sqf', line: 74, reason: 'False positive: the function is assigned in another file.' },
    { code: 'SPE2', file: 'producer/runtime/replay/read117.sqf', line: 5, reason: 'The compiler reports the enclosing block, not the offending line.' },
] };

function writeAllowlist(name, value) {
    const file = path.join(folder, name);
    fs.writeFileSync(file, JSON.stringify(value, null, 4));
    return file;
}

function evaluate(recorded, allowlist) {
    const findings = gate.parseOutput(recorded, SOURCES);
    const loaded = gate.loadAllowlist(allowlist);
    assert.equal(loaded.error, undefined, loaded.error);
    return { findings, result: gate.evaluate(findings, loaded.entries) };
}

function cases() {
    const allowlistFile = writeAllowlist('allowlist.json', EXPECTED);

    const parsed = gate.parseOutput(RECORDED, SOURCES);
    assert.equal(parsed.length, 5, 'five findings, including the file-level one');
    const spE2 = parsed.find(item => item.code === 'SPE2');
    assert.equal(spE2.file, 'producer/runtime/replay/read117.sqf', 'the temporary addon path maps to the source path');
    assert.equal(spE2.line, 5);
    const fnl = parsed.find(item => item.code === 'FNL');
    assert.equal(fnl.file, 'producer/runtime/replay/read117.sqf');
    assert.equal(fnl.line, null, 'a file-level finding has no line');
    assert.equal(parsed.some(item => item.message.includes('HEMTT exited')), false, 'compiler noise is not a finding');

    const accepted = evaluate(RECORDED, allowlistFile);
    assert.equal(accepted.result.unlisted.length, 0, 'an allowlisted error passes');
    assert.equal(accepted.result.accepted.length, 2);
    assert.equal(accepted.result.stale.length, 0);
    const pass = gate.summarise({ fileCount: 53, version: 'hemtt 1.24.0', findings: accepted.findings, result: accepted.result });
    assert.match(pass, /^Result: PASS/m);

    const newError = RECORDED + '\n' + block('error', 'SPE2', 'SQF Syntax could not be parsed', 'warmup.sqf', 119);
    const failed = evaluate(newError, allowlistFile);
    assert.equal(failed.result.unlisted.length, 1, 'an error that is not allowlisted fails');
    assert.equal(failed.result.unlisted[0].file, 'producer/runtime/replay/warmup.sqf');
    const fail = gate.summarise({ fileCount: 53, version: 'hemtt 1.24.0', findings: failed.findings, result: failed.result });
    assert.match(fail, /^Result: FAIL/m);

    const moved = RECORDED.replace('read117.sqf:5:19', 'read117.sqf:9:19');
    const movedResult = evaluate(moved, allowlistFile);
    assert.equal(movedResult.result.unlisted.length, 1, 'the same code at a new line is a new finding');
    assert.equal(movedResult.result.stale.length, 1, 'the old entry is reported as stale');

    const quiet = gate.parseOutput('', SOURCES);
    assert.equal(quiet.length, 0, 'empty output has no findings');
    assert.equal(gate.compilerFailure([], 1), true, 'a compiler failure with no finding fails');
    assert.equal(gate.compilerFailure(quiet, 0), false, 'a clean run reports nothing');

    const badAllowlist = writeAllowlist('bad.json', { findings: [{ code: 'SPE2', file: 'x.sqf' }] });
    assert.match(gate.loadAllowlist(badAllowlist).error, /reason/, 'an entry without a reason is refused');

    const noFindings = writeAllowlist('none.json', {});
    assert.match(gate.loadAllowlist(noFindings).error, /findings array/, 'the allowlist shape is checked');

    const missingTool = spawnSync(process.execPath, [script], {
        cwd: folder,
        encoding: 'utf8',
        env: { ...process.env, PATH: folder },
    });
    assert.equal(missingTool.status, 3, 'a missing hemtt exits 3');
    assert.match(missingTool.stderr, /hemtt is not on the PATH/, 'the message names the tool');
    assert.equal(fs.existsSync(path.join(__dirname, '..', '..', 'addons', 'zz_runtime_check')), false, 'no temporary addon is left behind');

    return ['parse', 'allowlisted error passes', 'new error fails', 'moved error fails', 'empty output', 'allowlist shape', 'missing hemtt'];
}

try {
    const passed = cases();
    process.stdout.write('Runtime SQF gate test: ' + passed.length + ' cases pass\n');
} finally {
    fs.rmSync(folder, { recursive: true, force: true });
}
