'use strict';
// The headless call check against synthetic runtimes. No game and no HEMTT: a
// temporary folder holds one bootstrap and the files it compiles, so each case
// states one rule about how a name is resolved.
// Usage: node validation/tests/check-headless-calls.cjs

const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const gate = require('../check-headless-calls.cjs');

const script = path.join(__dirname, '..', 'check-headless-calls.cjs');
const folder = fs.mkdtempSync(path.join(os.tmpdir(), 'headless-calls-'));

function runtime(name, files) {
    const root = path.join(folder, name);
    fs.mkdirSync(path.join(root, 'replay'), { recursive: true });
    for (const [file, body] of Object.entries(files)) {
        fs.writeFileSync(path.join(root, 'replay', file), body);
    }
    return root;
}

function calls(result) {
    return result.missing.map(item => item.name + '@' + item.file + ':' + item.line);
}

function compiled(file) {
    return 'call compile preprocessFileLineNumbers "replay\\' + file + '";\n';
}

function cases() {
    const straight = runtime('straight', {
        'headless.sqf': compiled('a.sqf') + compiled('b.sqf'),
        'a.sqf': 'BRP_fnc_one={private _x=[1] call BRP_fnc_two;};\n',
        'b.sqf': 'BRP_fnc_two={private _y=[2] call BRP_fnc_one;};\n',
    });
    assert.deepEqual(calls(gate.inspect(straight)), [], 'a name defined in a later compiled file resolves');
    assert.equal(gate.inspect(straight).files.length, 2, 'the compile list is read, not the folder');

    const gap = runtime('gap', {
        'headless.sqf': compiled('a.sqf'),
        'a.sqf': 'BRP_fnc_one={\n    call BRP_fnc_gone;\n};\n',
    });
    assert.deepEqual(calls(gate.inspect(gap)), ['BRP_fnc_gone@replay/a.sqf:2'], 'an undefined name is named with its line');
    assert.match(spawnSync(process.execPath, [script, '--runtime', gap], { encoding: 'utf8' }).stdout, /Result: FAIL/);
    assert.equal(spawnSync(process.execPath, [script, '--runtime', gap], { encoding: 'utf8' }).status, 1, 'a gap exits 1');

    const stubbed = runtime('stubbed', {
        'headless.sqf': compiled('a.sqf') + 'BRP_fnc_gone={};\n',
        'a.sqf': 'BRP_fnc_one={call BRP_fnc_gone;};\n',
    });
    assert.deepEqual(calls(gate.inspect(stubbed)), [], 'a stub in the bootstrap resolves the call');
    assert.equal(gate.inspect(stubbed).stubs.size, 1);
    assert.equal(spawnSync(process.execPath, [script, '--runtime', stubbed], { encoding: 'utf8' }).status, 0, 'a closed set exits 0');

    const skipped = runtime('skipped', {
        'headless.sqf': compiled('a.sqf'),
        'a.sqf': 'BRP_fnc_one={call BRP_fnc_onlyDrawn;};\n',
        'drawn.sqf': 'BRP_fnc_onlyDrawn={};\n',
    });
    assert.deepEqual(calls(gate.inspect(skipped)), ['BRP_fnc_onlyDrawn@replay/a.sqf:1'], 'a definition in a skipped file does not resolve, and its own calls are not read');

    const comments = runtime('comments', {
        'headless.sqf': compiled('a.sqf'),
        'a.sqf': '// call BRP_fnc_comment;\n/* call BRP_fnc_block; */\nBRP_fnc_one={/* BRP_fnc_named={}; */};\n',
    });
    const commented = gate.inspect(comments);
    assert.deepEqual(calls(commented), [], 'a commented call is not a call');
    assert.equal(commented.defined.has('BRP_fnc_named'), false, 'a commented assignment does not define');

    const shapes = runtime('shapes', {
        'headless.sqf': compiled('a.sqf'),
        'a.sqf': 'BRP_fnc_one={\n    call (missionNamespace getVariable ["BRP_fnc_built",""]);\n    call _local;\n    spawn BRP_fnc_one;\n};\n',
    });
    assert.deepEqual(calls(gate.inspect(shapes)), [], 'a built name, a local name and a spawn of a defined name are not gaps');

    const twice = runtime('twice', {
        'headless.sqf': compiled('a.sqf'),
        'a.sqf': 'BRP_fnc_one={call BRP_fnc_gone; call BRP_fnc_gone;};\n',
    });
    assert.deepEqual(calls(gate.inspect(twice)), ['BRP_fnc_gone@replay/a.sqf:1'], 'one line states a name once');

    const absent = runtime('absent', {
        'headless.sqf': compiled('a.sqf'),
    });
    assert.equal(spawnSync(process.execPath, [script, '--runtime', absent], { encoding: 'utf8' }).status, 2, 'a compiled file that is absent is a setup fault');

    const nowhere = path.join(folder, 'nowhere');
    fs.mkdirSync(nowhere);
    assert.equal(spawnSync(process.execPath, [script, '--runtime', nowhere], { encoding: 'utf8' }).status, 2, 'no bootstrap is a setup fault');

    const stateGap = runtime('state-gap', {
        'headless.sqf': compiled('a.sqf'),
        'a.sqf': 'BRP_fnc_one={\n    private _v=BRP_lightOverride;\n};\n',
    });
    assert.deepEqual(gate.inspect(stateGap).state.map(item => item.name), ['BRP_lightOverride'], 'a state read with no assignment in the set is named once');
    assert.equal(spawnSync(process.execPath, [script, '--runtime', stateGap], { encoding: 'utf8' }).status, 1, 'an open state name exits 1');

    const stateSet = runtime('state-set', {
        'headless.sqf': compiled('a.sqf') + 'BRP_lightOverride=false;\n',
        'a.sqf': 'BRP_fnc_one={if (BRP_lightOverride) then {};\n    BRP_lightDate=[];\n};\n',
    });
    assert.deepEqual(gate.inspect(stateSet).state, [], 'a stated name passes and an assignment target is not a read');

    const stateGuard = runtime('state-guard', {
        'headless.sqf': compiled('a.sqf'),
        'a.sqf': 'BRP_fnc_one={\n    if (!isNil "BRP_layerIds" && {1 in BRP_layerIds}) then {};\n};\n',
    });
    assert.deepEqual(gate.inspect(stateGuard).state, [], 'a name the set guards with isNil is closed');

    const stateProvided = runtime('state-provided', {
        'headless.sqf': compiled('a.sqf'),
        'a.sqf': 'BRP_fnc_one={if (BRP_bakeGroups>0) then {};\n};\n',
    });
    assert.deepEqual(gate.inspect(stateProvided).state, [], 'a name the mission init provides is not a runtime gap');

    const stateString = runtime('state-string', {
        'headless.sqf': compiled('a.sqf'),
        'a.sqf': 'BRP_fnc_one={private _v=missionNamespace getVariable ["BRP_absent",0];\n};\n',
    });
    assert.deepEqual(gate.inspect(stateString).state, [], 'a name inside a string is not a read');

    const real = path.join(__dirname, '..', '..', 'producer', 'runtime');
    const live = gate.inspect(real);
    assert.deepEqual(calls(live), [], 'the shipped runtime states every name its compiled set calls');
    assert.equal(spawnSync(process.execPath, [script], { encoding: 'utf8' }).status, 0, 'the default runtime passes');

    return ['resolved across files', 'gap named', 'stub resolves', 'skipped file', 'comments', 'call shapes', 'one finding a line', 'absent file', 'no bootstrap', 'shipped runtime', 'state gap named', 'state set', 'state guard', 'state provided', 'state string'];
}

try {
    const passed = cases();
    process.stdout.write('Headless call check test: ' + passed.length + ' cases pass\n');
} finally {
    fs.rmSync(folder, { recursive: true, force: true });
}
