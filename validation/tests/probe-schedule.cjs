'use strict';
// Checks the `--do` schedule: its syntax, its ordering and the entries it
// refuses. No Arma install, no display and no network.
// Usage: node validation/tests/probe-schedule.cjs

const assert = require('node:assert/strict');
const {
    VARIABLE, ScheduleError, entryOf, scheduleOf, literalOf, statementOf, lines
} = require('../probe-schedule.cjs');

let checks = 0;

function ok(condition, what) {
    checks += 1;
    assert.equal(Boolean(condition), true, what);
}

function equal(actual, expected, what) {
    checks += 1;
    assert.deepEqual(actual, expected, what);
}

// An entry the run must refuse, and the words the operator needs to see.
function refused(text, expected) {
    checks += 1;
    assert.throws(() => entryOf(text), error => {
        assert.ok(error instanceof ScheduleError, 'a refused entry raises a ScheduleError');
        assert.ok(error.message.includes(expected),
            'the refusal states `' + expected + '`, and it states `' + error.message + '`');
        return true;
    }, 'the entry `' + String(text) + '` is refused');
}

// A small reader for the array literal the mission carries, so the test weighs
// what the probe will read and not only the text this module wrote.
function readLiteral(text) {
    const pairs = [];
    const pair = /\[(\d+),"/g;
    let found;
    while ((found = pair.exec(text)) !== null) {
        let cursor = pair.lastIndex;
        let value = '';
        while (cursor < text.length) {
            if (text[cursor] === '"') {
                if (text[cursor + 1] === '"') {
                    value += '"';
                    cursor += 2;
                    continue;
                }
                cursor += 1;
                break;
            }
            value += text[cursor];
            cursor += 1;
        }
        pairs.push([Number(found[1]), value]);
        pair.lastIndex = cursor;
    }
    return pairs;
}

// 1. One entry states a time and a statement.
{
    equal(entryOf('5000:[false] call BRP_fnc_probeKey'), { at: 5000, sqf: '[false] call BRP_fnc_probeKey' },
        'a stated entry parses to its time and its statement');
    equal(entryOf('  8000 : [true] call BRP_fnc_probeKey  '), { at: 8000, sqf: '[true] call BRP_fnc_probeKey' },
        'space around the time and the statement is not a value');
    equal(entryOf('0:call BRP_fnc_probeSeek'), { at: 0, sqf: 'call BRP_fnc_probeSeek' },
        'the first millisecond is a time');
    equal(entryOf('12000:[300,400] call BRP_fnc_probeCamera'), { at: 12000, sqf: '[300,400] call BRP_fnc_probeCamera' },
        'a statement may state a list');
    equal(entryOf('15000:BRP_flag="a"'), { at: 15000, sqf: 'BRP_flag="a"' },
        'a statement may state a quoted value');
    ok(entryOf('15000:{_x} forEach [1]').sqf.includes('{_x}'), 'a statement may state a code block');
}

// 2. The schedule runs in time order, and one time keeps the stated order.
{
    const ordered = scheduleOf(['12000:c', '5000:a', '8000:b']);
    equal(ordered.map(entry => entry.at), [5000, 8000, 12000], 'entries parse into time order whatever the stated order');
    equal(ordered.map(entry => entry.sqf), ['a', 'b', 'c'], 'each statement travels with its time');

    const same = scheduleOf(['9000:second', '9000:first', '9000:third']);
    equal(same.map(entry => entry.sqf), ['second', 'first', 'third'],
        'entries at one time keep the order the operator stated');
    equal(same.map(entry => entry.at), [9000, 9000, 9000], 'entries at one time all keep that time');

    equal(scheduleOf([]), [], 'no entry is an empty schedule');
    equal(scheduleOf(undefined), [], 'an absent list is an empty schedule');
    equal(scheduleOf(['1000:a']).length, 1, 'one entry is a schedule of one');
}

// 3. A malformed entry is refused, and the refusal names what is wrong.
{
    refused('pause', 'holds no colon');
    refused(':[false] call BRP_fnc_probeKey', 'states no time before the colon');
    refused('5000:', 'states no statement after the colon');
    refused('5000:   ', 'states no statement after the colon');
    refused('', 'the entry is empty');
    refused('   ', 'the entry is empty');
    refused('5.5:call BRP_fnc_probeKey', 'the time is a whole number of milliseconds');
    refused('-5000:call BRP_fnc_probeKey', 'the time is a whole number of milliseconds');
    refused('+5000:call BRP_fnc_probeKey', 'the time is a whole number of milliseconds');
    refused('1e3:call BRP_fnc_probeKey', 'the time is a whole number of milliseconds');
    refused('5s:call BRP_fnc_probeKey', 'the time is a whole number of milliseconds');
    refused('5000:call BRP_fnc_probeKey\n5000:call BRP_fnc_probeKey', 'the statement holds a line break');
    refused(5000, 'the value is not text');
    refused(undefined, 'the value is not text');

    checks += 1;
    assert.throws(() => scheduleOf('5000:a'), error => error instanceof ScheduleError
        && error.message.includes('the entries are not a list'), 'a stated list is required');

    checks += 1;
    assert.throws(() => scheduleOf(['5000:a', 'bad']), error => error.message.includes('(entry 2)'),
        'a refused entry states which entry it is');
}

// 4. The mission literal the probe reads is the schedule, and a quote survives.
{
    const schedule = scheduleOf(['5000:[false] call BRP_fnc_probeKey', '15000:BRP_flag="a"']);
    equal(literalOf(schedule), '[[5000,"[false] call BRP_fnc_probeKey"],[15000,"BRP_flag=""a"""]]',
        'the literal states each pair and doubles a quote');
    equal(readLiteral(literalOf(schedule)), [[5000, '[false] call BRP_fnc_probeKey'], [15000, 'BRP_flag="a"']],
        'the literal reads back as the schedule it was written from');
    equal(literalOf([]), '[]', 'an empty schedule is an empty array');

    equal(statementOf(schedule).startsWith(VARIABLE + ' = [['), true, 'the statement names the variable the probe reads');
    ok(statementOf(schedule).endsWith(';\n'), 'the statement ends with a semicolon and a newline');
    equal(statementOf([]), '', 'a run with no entry adds no line to the mission');

    equal(lines(scheduleOf(['5000:a', '8000:b'])), ['  do       1. 5000 ms  a', '  do       2. 8000 ms  b'],
        'the header states each entry with its time');
}

console.log('probe-schedule test: ' + checks + ' checks passed');
