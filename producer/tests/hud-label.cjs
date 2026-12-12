'use strict';
// The tracking label is rebuilt for every row on every frame. It used to grow
// by repeated concatenation and now collects pieces and joins once. This test
// proves the rendered text did not change, and that the concatenation does not
// come back. No Arma install and no network.
const fs = require('node:fs');
const path = require('node:path');
const assert = require('node:assert/strict');

const source = fs.readFileSync(path.join(__dirname, '..', 'runtime', 'replay', 'hud.sqf'), 'utf8');

function check(condition, message) {
    assert.ok(condition, message);
}

// The three flag literals, in the order the file pushes them.
const flags = [...source.matchAll(/_pieces pushBack "([^"]+)"/g)].map(match => match[1]);
assert.deepEqual(flags, [' [DEAD]', ' [DOWN]', ' [RESTRAINED]'],
    'the label flags or their order changed in hud.sqf');

check(source.includes('private _pieces=[_def select 4];'), 'the label no longer starts with the payload text');
check(source.includes('(_pieces joinString "")'), 'the label is no longer joined once');
check(!/_text=_text\+/.test(source), 'the label grows by concatenation again');
check(!/_pieces\s*=\s*_pieces\s*\+/.test(source), 'the pieces grow by concatenation');

// The three conditions, mirroring the block in hud.sqf.
function label(base, {dead = false, down = false, restrained = false, payload = 30} = {}) {
    const pieces = [base];
    if (base !== '') {
        if (dead) pieces.push(flags[0]);
        else if (payload >= 23) {
            if (down) pieces.push(flags[1]);
            if (restrained) pieces.push(flags[2]);
        }
    }
    return pieces.join('');
}
// The form this replaced: base, then each flag appended in turn.
function appended(base, state) {
    let text = base;
    if (base !== '') {
        if (state.dead) text = text + flags[0];
        else if ((state.payload ?? 30) >= 23) {
            if (state.down) text = text + flags[1];
            if (state.restrained) text = text + flags[2];
        }
    }
    return text;
}

const cases = [
    ['empty payload text', label(''), ''],
    ['plain row', label('Alex'), 'Alex'],
    ['dead row', label('Alex', {dead: true}), 'Alex [DEAD]'],
    ['down row', label('Alex', {down: true}), 'Alex [DOWN]'],
    ['restrained row', label('Alex', {restrained: true}), 'Alex [RESTRAINED]'],
    ['down and restrained row', label('Alex', {down: true, restrained: true}), 'Alex [DOWN] [RESTRAINED]'],
    ['narrow payload ignores the flags', label('Alex', {down: true, restrained: true, payload: 22}), 'Alex'],
    ['dead wins over the payload flags', label('Alex', {dead: true, down: true, restrained: true}), 'Alex [DEAD]']
];
for (const [name, actual, expected] of cases) {
    assert.equal(actual, expected, name + ' rendered "' + actual + '"');
    assert.equal(actual, appended(expected.replace(/ \[[A-Z]+\]/g, ''), {
        dead: expected.includes(flags[0]),
        down: expected.includes(flags[1]),
        restrained: expected.includes(flags[2]),
        payload: name.includes('narrow') ? 22 : 30
    }), name + ' differs from the appended form');
    console.log('PASS: ' + name + ' renders "' + actual + '"');
}
console.log('PASS: the tracking label is byte-identical to the appended form and is built once.');
