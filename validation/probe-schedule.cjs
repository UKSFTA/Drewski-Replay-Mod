'use strict';
// `--do` turns an interaction into data. One entry states a replay time in
// milliseconds and a statement the probe runs at that time:
//
//     --do "5000:[false] call BRP_fnc_probeKey"
//
// The probe runs the schedule on its schedule clock. While the replay plays,
// that clock follows the replay position. While the replay is paused, it
// follows the wall clock, so a pause costs exactly the time it holds and a
// resume three seconds after a pause states 3000 more than the pause. Every
// control line states the replay time it ran at, so a report never claims a
// position the replay did not reach.
//
// This module owns the syntax and the ordering only. It has no client, no
// display and no network, so the rules are tested without the game.

const VARIABLE = 'BRP_probeDo';
const STATED = '--do states <ms>:<sqf>';

class ScheduleError extends Error {}

// A whole number of milliseconds, then a statement. A time is digits and
// nothing else, so `-1`, `5.5`, `1e3` and `+5` are refused rather than
// rounded into a time the operator did not state.
function entryOf(text, index) {
    const where = index === undefined ? '' : ' (entry ' + (index + 1) + ')';
    if (typeof text !== 'string') {
        throw new ScheduleError(STATED + where + ', and the value is not text');
    }
    const stated = text.trim();
    if (stated === '') throw new ScheduleError(STATED + where + ', and the entry is empty');
    const at = stated.indexOf(':');
    if (at < 0) throw new ScheduleError(STATED + where + ', and `' + stated + '` holds no colon');
    const time = stated.slice(0, at).trim();
    const sqf = stated.slice(at + 1).trim();
    if (time === '') {
        throw new ScheduleError(STATED + where + ', and `' + stated + '` states no time before the colon');
    }
    if (!/^\d+$/.test(time)) {
        throw new ScheduleError(STATED + where
            + ', and the time is a whole number of milliseconds, and `' + time + '` is not');
    }
    if (sqf === '') {
        throw new ScheduleError(STATED + where + ', and `' + stated + '` states no statement after the colon');
    }
    // One line, because the entry becomes one line of the mission's init and
    // one mark in the report.
    if (/[\r\n]/.test(sqf)) {
        throw new ScheduleError(STATED + where + ', and the statement holds a line break');
    }
    if (/[\u0000-\u0008\u000b\u000c\u000e-\u001f]/.test(sqf)) {
        throw new ScheduleError(STATED + where + ', and the statement holds a control character');
    }
    return { at: Number(time), sqf };
}

// The schedule runs in time order. Two entries at one time keep the order the
// operator stated, so a sequence at one millisecond is legal and repeats itself
// exactly.
function scheduleOf(entries) {
    const stated = entries === undefined ? [] : entries;
    if (!Array.isArray(stated)) throw new ScheduleError(STATED + ', and the entries are not a list');
    const schedule = stated.map((entry, index) => {
        const parsed = entryOf(entry, index);
        Object.defineProperty(parsed, 'stated', { value: index, enumerable: false });
        return parsed;
    });
    return schedule.sort((left, right) => (left.at - right.at) || (left.stated - right.stated));
}

// The schedule as the SQF array the mission states: [[ms,"statement"],...]. A
// quote inside a statement is doubled, which is how SQF quotes a string.
function literalOf(schedule) {
    const list = (schedule === undefined ? [] : schedule)
        .map(entry => '[' + entry.at + ',"' + String(entry.sqf).split('"').join('""') + '"]')
        .join(',');
    return '[' + list + ']';
}

// The init line the copy carries, or an empty string when the run states no
// entry, so a run without `--do` adds nothing to the mission.
function statementOf(schedule) {
    if (schedule === undefined || schedule.length === 0) return '';
    return VARIABLE + ' = ' + literalOf(schedule) + ';\n';
}

// One line per entry, for the run header and the evidence.
function lines(schedule) {
    return (schedule === undefined ? [] : schedule).map((entry, index) =>
        '  do       ' + (index + 1) + '. ' + entry.at + ' ms  ' + entry.sqf);
}

module.exports = { VARIABLE, ScheduleError, entryOf, scheduleOf, literalOf, statementOf, lines };
