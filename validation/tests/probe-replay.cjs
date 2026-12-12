'use strict';
// Checks the replay probe's marker parser and its verdict against synthetic
// reports, and the two exit codes the command states for an input it cannot
// use. No Arma install, no display and no network.
// Usage: node validation/tests/probe-replay.cjs

const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { member, savePbo, openPbo, unpack } = require('../../producer/portable/lib/pbo-runtime.cjs');
const {
    parseLines, parseText, judge, maxGap, fallbackClasses,
    boundFor, probeCopy, probeInit, parseArguments, settingOf, seekOf, portOf,
    serverConfig, serverBasicConfig, fidDifference, pairRow, clockOf, driftOf, driftJudgement,
    runtimePlan, checkoutRevision,
    FRAME_CEILING_MS, CLOCK_SHARE, LOAD_ALLOWANCE, RUN_SLACK, DEFAULT_TIMEOUT
} = require('../probe-replay.cjs');

const script = path.join(__dirname, '..', 'probe-replay.cjs');
const folder = fs.mkdtempSync(path.join(os.tmpdir(), 'probe-replay-test-'));
let checks = 0;

function ok(condition, what) {
    checks += 1;
    assert.equal(Boolean(condition), true, what);
}

function equal(actual, expected, what) {
    checks += 1;
    assert.deepEqual(actual, expected, what);
}

// A report quotes the string the mission logs and numbers the line first.
function line(body, at) {
    return { text: '19:05:49 "' + body + '"', at };
}

// One healthy run: the marks, no fallback, and a clock that keeps pace with
// the wall time it was read at.
function healthy(duration) {
    const end = duration === undefined ? 87788 : duration;
    return [
        line('DRPROBE|limit|240|15|120', 500),
        line('DREWSKI_PAGES|indexes=6|retained=true|chunks=6|ms=999', 900),
        line('DREWSKI_WARMUP|classes=3|anims=0|sounds=0|particles=2|ms=41', 950),
        line('DRPROBE|ready|1200|' + end + '|6|0', 1000),
        line('DRPROBE|step|t1|1000|60|5997', 2000),
        line('DRPROBE|step|t5|5000|60|62', 6000),
        line('DRPROBE|step|t10|10000|60|58', 11000),
        line('DRPROBE|end|' + end + '|duration', 1000 + end),
        line('DRPROBE|stopping|duration|' + end, 1000 + end)
    ];
}

function row(result, check) {
    const found = result.rows.find(entry => entry.check === check);
    ok(found !== undefined, 'a row named ' + check);
    return found;
}

// 1. The healthy record parses and passes with the codes the run states.
{
    const record = parseText(healthy().map(entry => entry.text).join('\r\n'), 1);
    ok(record.ready !== null, 'the ready mark parses');
    ok(record.ready.actors === 6 && record.ready.entities === 0, 'the ready mark states its counts');
    equal(record.steps.map(step => step.name), ['t1', 't5', 't10'], 'the three marks parse in order');
    ok(record.end !== null && record.end.reason === 'duration', 'the end mark parses');
    ok(record.safety === null, 'a healthy record states no safety');
    equal(record.cut, [], 'a healthy record cuts no marker');
}

// 2. The stamped record passes, and the table states every row.
{
    const result = judge(parseLines(healthy()));
    ok(result.pass, 'the healthy record passes');
    equal(result.code, 0, 'a pass returns 0');
    equal(result.rows.map(entry => entry.check),
        ['replay start', 'seek', 'runtime', 'warm-up', 'marks', 'replay end', 'safety',
            'backward seek', 'control', 'frame gap', 'fallback', 'clock', 'log integrity'],
        'the table holds every row in order');
    ok(result.rows.every(entry => entry.ok), 'every row of a healthy record is ok');
}

// 2b. The warm-up row weighs the pass the runtime runs.
{
    const text = healthy().map(entry => entry.text.replace(/^19:05:49 "/, '').replace(/"$/, ''));
    const stamped = (lines) => lines.map((body, at) => ({ text: body, at: at * 1000 }));
    equal(row(judge(parseLines(healthy())), 'warm-up').ok, true, 'a stated warm pass passes');

    const missing = text.filter(body => !body.includes('DREWSKI_WARMUP|'));
    equal(row(judge(parseLines(stamped(missing))), 'warm-up').ok, false,
        'a record with no warm line fails');

    const skipped = text.map(body => body.includes('DREWSKI_WARMUP|')
        ? 'DREWSKI_WARMUP|skipped=true'
        : body);
    equal(row(judge(parseLines(stamped(skipped))), 'warm-up').ok, false,
        'a skipped warm pass fails');

    const hit = text.map(body => body.includes('DREWSKI_WARMUP|')
        ? body.replace('|ms=41', '|ms=41|budget=hit|unwarmed=2')
        : body);
    equal(row(judge(parseLines(stamped(hit))), 'warm-up').ok, false,
        'a budget hit with no unwarmed line fails');

    const explained = hit.concat(['DREWSKI_WARMUP_UNWARMED|classes=B_MRAP_01_F,B_Soldier_F']);
    equal(row(judge(parseLines(stamped(explained))), 'warm-up').ok, true,
        'a budget hit that names its unwarmed classes passes');
}

// 3. The ceiling is the stated one, and a gap above it fails.
{
    const fast = healthy();
    const result = judge(parseLines(fast));
    ok(row(result, 'frame gap').ok, 'the measured gap of the healthy record is under the ceiling');
    equal(maxGapOf(parseLines(fast)), 62, 'the largest gap is the one the marks state');
    // The first second pays the one-off move type load, so a six second gap at
    // the 1 s mark is stated and does not fail the row.
    equal(maxGap(parseLines(healthy())), 62, 'the gap at the 1 s mark is not weighed');
    const slow = healthy().map(entry => entry.text.replace('|62', '|' + (FRAME_CEILING_MS + 1)));
    const failed = judge(parseText(slow.join('\r\n'), 1));
    equal(row(failed, 'frame gap').ok, false, 'a gap above the ceiling fails');
    equal(failed.code, 4, 'a failed row returns 4');
    ok(!failed.pass, 'a failed row fails the probe');
}

function maxGapOf(record) {
    return record.steps.filter(step => step.name !== 't1')
        .reduce((high, step) => Math.max(high, step.gapMs), 0);
}

// 4. A safety mark is never a pass, even with an end mark behind it.
{
    const lines = healthy().map(entry => entry.text);
    lines.push('19:07:00 "DRPROBE|safety|stall|32000"');
    const result = judge(parseText(lines.join('\r\n'), 1));
    equal(row(result, 'safety').ok, false, 'a safety mark fails the safety row');
    equal(result.code, 4, 'a safety end returns 4');
}

// 5. A replay that reached no end fails the end row.
{
    const lines = healthy().map(entry => entry.text).filter(text => !text.includes('|end|'));
    const result = judge(parseText(lines.join('\r\n'), 1));
    equal(row(result, 'replay end').ok, false, 'a record with no end fails');
    equal(row(result, 'clock').ok, false, 'a record with no end states no clock');
    equal(result.code, 4, 'a missing end returns 4');
}

// 6. A fallback line fails the fallback row of a vanilla replay.
{
    const lines = healthy().map(entry => entry.text).concat('19:06:00 DREWSKI_FALLBACK|class=B_Soldier_F');
    const result = judge(parseText(lines.join('\r\n'), 1));
    equal(row(result, 'fallback').ok, false, 'a fallback line fails');
    equal(result.code, 4, 'a fallback returns 4');
}

// 7. The clock row weighs the replay clock against the read time.
{
    const slow = healthy().map(entry => entry.text.replace('|87788|duration', '|20000|duration'));
    const record = parseText(slow.join('\r\n'), 1);
    const result = judge(record);
    equal(row(result, 'clock').ok, false, 'a clock that lags the wall time fails');
    equal(result.code, 4, 'a lagging clock returns 4');
    const stated = parseLines(healthy());
    ok(row(judge(stated), 'clock').ok, 'a clock that keeps pace passes');
    equal(CLOCK_SHARE, 0.95, 'the stated share is 95 percent');
}

// 8. A marked but unreadable line is counted, never thrown.
{
    const lines = healthy().map(entry => entry.text);
    lines.push('19:06:30 "DRPROBE|step|t15|1500');
    const record = parseText(lines.join('\r\n'), 1);
    equal(record.cut.length, 1, 'the cut marker is counted once');
    equal(row(judge(record), 'log integrity').ok, false, 'a cut marker fails the integrity row');
    equal(record.steps.length, 3, 'the readable marks survive a cut line');
}

// 9. A quoted line and a bare line parse the same.
{
    const bare = parseText(healthy().map(entry => entry.text.replace(/^19:05:49 "/, '').replace(/"$/, '')).join('\n'), 7);
    const quoted = parseText(healthy().map(entry => entry.text).join('\n'), 7);
    equal(bare.ready.actors, quoted.ready.actors, 'the quote does not change the ready mark');
    equal(bare.end.replayMs, quoted.end.replayMs, 'the quote does not change the end mark');
}

// 9b. The bound comes from the replay, so a run can always outlast it.
{
    equal(boundFor(612000), 612 + LOAD_ALLOWANCE + RUN_SLACK, 'a 612 s replay derives its bound');
    equal(boundFor(612000), 972, 'the derived bound of the 612 s replay is 972 s');
    equal(boundFor(87788), 448, 'the derived bound of the 88 s replay is 448 s');
    equal(boundFor(null), DEFAULT_TIMEOUT, 'a replay with no stated duration takes the default');
    equal(boundFor(0), DEFAULT_TIMEOUT, 'a zero duration takes the default');
}

// 9c. The fallback policy: strict by default, reported when allowed.
{
    const text = healthy().map(entry => entry.text.replace(/^19:05:49 "/, '').replace(/"$/, ''));
    const withFallback = text.concat([
        'DREWSKI_FALLBACK|class=B_MRAP_01_F|model=none',
        'DREWSKI_FALLBACK|class=rhs_btr80|model=none'
    ]);
    const stamped = withFallback.map((body, at) => ({ text: body, at: at * 1000 }));
    const strict = judge(parseLines(stamped));
    equal(row(strict, 'fallback').ok, false, 'the strict policy fails on a fallback');
    equal(strict.code, 4, 'the strict policy returns 4');
    ok(/no DREWSKI_FALLBACK line/.test(row(strict, 'fallback').expected), 'the strict row states its contract');

    const allowed = judge(parseLines(stamped), { fallback: 'allow' });
    equal(row(allowed, 'fallback').ok, true, 'the allowed policy reports and does not fail');
    ok(/2/.test(row(allowed, 'fallback').measured), 'the allowed row states the count');
    ok(/B_MRAP_01_F/.test(row(allowed, 'fallback').measured), 'the allowed row names a missing class');
    ok(/allowed/.test(row(allowed, 'fallback').expected), 'the allowed row states that content was allowed');
    equal(allowed.code, 0, 'an allowed fallback still passes the run');

    const many = allowed;
    const four = text.concat([
        'DREWSKI_FALLBACK|class=A|model=none',
        'DREWSKI_FALLBACK|class=B|model=none',
        'DREWSKI_FALLBACK|class=C|model=none',
        'DREWSKI_FALLBACK|class=D|model=none'
    ]);
    equal(fallbackClasses(parseLines(four.map((body, at) => ({ text: body, at })))).length, 4,
        'every stale class is collected');
    ok(/\.\.\./.test(row(judge(parseLines(four.map((body, at) => ({ text: body, at }))),
        { fallback: 'allow' }), 'fallback').measured), 'a run names three classes and states there are more');
    ok(many !== null, 'the allowed policy holds its record');
}

// 9d. The runtime policy: auto ships only on a mismatch, and nothing ships in
// silence.
{
    const stated = { revision: '20261212.2', absent: false };

    const match = runtimePlan('auto', '20261212.2', stated);
    equal(match.ship, false, 'auto ships nothing when the revisions match');
    ok(/matches 20261212\.2/.test(match.text), 'auto states the match');
    ok(/nothing shipped/.test(match.text), 'auto states that nothing shipped');

    const differ = runtimePlan('auto', '20261211.1', stated);
    equal(differ.ship, true, 'auto ships when the revisions differ');
    ok(/differs from 20261212\.2/.test(differ.text), 'auto names the two revisions');
    ok(/warmup\.sqf/.test(differ.text) && /powertrain\.sqf/.test(differ.text),
        'auto names the files it shipped');

    const none = runtimePlan('auto', '', stated);
    equal(none.ship, true, 'auto ships when the archive states no revision');
    ok(/states no revision/.test(none.text), 'auto states that the archive carries none');

    const kept = runtimePlan('archive', '20261211.1', stated);
    equal(kept.ship, false, 'archive never ships');
    ok(/weighed as built/.test(kept.text), 'archive states that the replay was weighed as built');

    const forced = runtimePlan('checkout', '20261212.2', stated);
    equal(forced.ship, true, 'checkout ships even when the revisions match');
    ok(/shipped from the checkout/.test(forced.text), 'checkout states what it shipped');

    const absent = runtimePlan('auto', '20261211.1', { revision: '', absent: true });
    equal(absent.ship, true, 'a checkout with no version file still ships under auto');
    ok(/no producer\/runtime\/replay\/version\.sqf/.test(absent.text),
        'a checkout with no version file states that in the row');

    const checkout = checkoutRevision();
    ok(typeof checkout.revision === 'string', 'the checkout revision reads as a string');
    ok(checkout.absent === false || checkout.revision === '',
        'an absent version file is stated and does not throw');
}

// 9e. A lost focus is a control failure, and it is named as one.
{
    const text = healthy().map(entry => entry.text.replace(/^19:05:49 "/, '').replace(/"$/, ''));
    const stamped = (lines) => lines.map((body, at) => ({ text: body, at: at * 1000 }));

    const held = judge(parseLines(healthy()));
    equal(row(held, 'control').ok, true, 'a run that held focus passes the control row');
    ok(/held for the whole run/.test(row(held, 'control').measured), 'the control row states that focus held');

    const lost = text.slice(0, 4).concat([
        'DRPROBE|focus|0|5000',
        'DRPROBE|state|focus=0|playing=1|loading=0|t=5000',
        'DRPROBE|safety|control|5000',
        'DRPROBE|stopping|control|5000'
    ]);
    const control = judge(parseLines(stamped(lost)));
    equal(row(control, 'control').ok, false, 'a lost focus fails the control row');
    ok(/CONTROL FAILURE/.test(row(control, 'control').measured), 'the row names it a control failure');
    equal(row(control, 'safety').ok, false, 'the safety row still reports the end');
    ok(/control/.test(row(control, 'safety').measured), 'the safety row names the control reason');
    equal(control.code, 4, 'a control failure fails the run');

    const regained = text.slice(0, 4).concat([
        'DRPROBE|focus|0|5000',
        'DRPROBE|focus|1|5000'
    ]).concat(text.slice(4));
    const recovered = judge(parseLines(stamped(regained)));
    equal(row(recovered, 'control').ok, true, 'a focus loss that was regained passes the control row');
    ok(/regained/.test(row(recovered, 'control').measured), 'the row states that focus was regained');
}

// 10. The command states 2 for an input it cannot read and 3 for a
// prerequisite it names, and never launches for either.
{
    const missing = spawnSync(process.execPath, [script, path.join(folder, 'absent.pbo')], { encoding: 'utf8' });
    equal(missing.status, 2, 'an absent input returns 2');
    ok(/no file at/.test(missing.stderr), 'an absent input is named');

    const nothing = path.join(folder, 'not-a-replay.pbo');
    fs.writeFileSync(nothing, 'not a pbo\n');
    const unreadable = spawnSync(process.execPath, [script, nothing], { encoding: 'utf8' });
    equal(unreadable.status, 2, 'a file that is not a PBO returns 2');
    ok(/is not a replay PBO/.test(unreadable.stderr), 'a file that is not a PBO is named');

    // A replay whose manifest states 612 s, so a 60 s bound cannot outlast it.
    const long = path.join(folder, 'long.Farabad.pbo');
    savePbo(long, [
        member('init.sqf', Buffer.from('BRP_probe = true;\n')),
        member('replay\\manifest.sqf', Buffer.from('[1,"Farabad","Probe",612000,15000,42,[],[0,0,0],[]]'))
    ]);
    const refused = spawnSync(process.execPath, [script, long, '--timeout', '60'], { encoding: 'utf8' });
    equal(refused.status, 2, 'a bound below the replay is refused with 2');
    ok(/612 s and this run needs at least 972 s/.test(refused.stderr), 'the refusal names the duration and the minimum');
    ok(/--timeout 972/.test(refused.stderr), 'the refusal states the bound to use');

    const fixture = path.join(folder, 'fixture.pbo');
    fs.writeFileSync(fixture, 'still not a pbo\n');
    const named = spawnSync(process.execPath, [script, fixture], {
        encoding: 'utf8',
        env: Object.assign({}, process.env, { BRP_PROTON: path.join(folder, 'no-proton') })
    });
    equal(named.status, 3, 'a missing prerequisite returns 3');
    ok(/Proton is absent/.test(named.stderr), 'the missing prerequisite is named');
}

// 11. `--set` states a runtime gate, in both argument forms, repeatably.
{
    const both = parseArguments(['node', 's', 'r.pbo',
        '--set', 'BRP_pool=false', '--set=BRP_warmup=false', '--allow-fallback']);
    equal(both.settings, [{ name: 'BRP_pool', value: 'false' }, { name: 'BRP_warmup', value: 'false' }],
        'both forms parse and keep their order');
    equal(both.fallback, 'allow', 'a setting does not disturb another option');
    equal(parseArguments(['node', 's', 'r.pbo']).settings, [], 'no --set states no setting');

    const spaced = parseArguments(['node', 's', 'r.pbo', '--set', ' BRP_date = [2035,6,6,12,0] ']);
    equal(spaced.settings, [{ name: 'BRP_date', value: '[2035,6,6,12,0]' }],
        'surrounding space is trimmed and the value keeps its own');

    const refuses = (pair, what) => {
        checks += 1;
        assert.throws(() => settingOf(pair), /./, what);
    };
    refuses('noequals', 'a pair with no equals is refused');
    refuses('1bad=1', 'a name that is not an identifier is refused');
    refuses('BRP_probe=false', 'the probe gate is refused');
    refuses('A=', 'a name with no value is refused');
    refuses('A B=1', 'a name with a space is refused');
    checks += 1;
    assert.throws(() => parseArguments(['node', 's', 'r.pbo', '--set']), /none is stated/,
        'a trailing --set is refused');
}

// 12. The setting lines land in the copy's init.sqf beside BRP_probe, in order,
// and every other member is unchanged.
{
    const input = path.join(folder, 'plain.Farabad.pbo');
    const body = 'if (!hasInterface) exitWith {};\n[] spawn (compile preprocessFileLineNumbers "replay\\bootstrap.sqf");\n';
    savePbo(input, [
        member('init.sqf', Buffer.from(body)),
        member('replay\\manifest.sqf', Buffer.from('[1,"Farabad","Probe",1000,15000,42,[],[0,0,0],[]]')),
        member('replay\\bootstrap.sqf', Buffer.from('// untouched\n'))
    ]);
    const copy = path.join(folder, 'copy.Farabad.pbo');
    const probe = path.join(__dirname, '..', '..', 'producer', 'runtime', 'replay', 'probe.sqf');
    const settings = [{ name: 'BRP_pool', value: 'false' }, { name: 'BRP_warmup', value: 'false' }];
    const written = probeCopy(input, copy, probe, settings);
    equal(written.injected, 2, 'the copy counts the edited init and the added probe');

    const members = openPbo(copy);
    const init = unpack(members.find(entry => entry.name.toLowerCase() === 'init.sqf')).toString('utf8');
    equal(init,
        '// Probe copy: the replay starts and ends itself and states what it did.\n'
        + 'BRP_probe = true;\n'
        + 'BRP_probeSettings = [["BRP_pool","false"],["BRP_warmup","false"]];\n'
        + 'BRP_pool = false;\nBRP_warmup = false;\n'
        + 'call compile preprocessFileLineNumbers "replay\\probe.sqf";\n'
        + body,
        'the settings follow BRP_probe in both forms and the archived init follows them');
    ok(members.some(entry => entry.name.toLowerCase() === 'replay\\probe.sqf'), 'the probe mode is added');
    equal(unpack(members.find(entry => entry.name.toLowerCase() === 'replay\\manifest.sqf')).toString('utf8'),
        '[1,"Farabad","Probe",1000,15000,42,[],[0,0,0],[]]', 'another member is unchanged');

    const bare = path.join(folder, 'bare.Farabad.pbo');
    probeCopy(input, bare, probe, []);
    const bareInit = unpack(openPbo(bare).find(entry => entry.name.toLowerCase() === 'init.sqf')).toString('utf8');
    ok(!/BRP_pool/.test(bareInit) && /BRP_probe = true;/.test(bareInit),
        'a run with no --set injects the probe gate alone');

    // A value that holds a quote is escaped so the pair list compiles back to it.
    const quoted = path.join(folder, 'quoted.Farabad.pbo');
    const pairs = probeInit([{ name: 'BRP_face', value: '"PersianHead_A3_01"' }]);
    ok(pairs.includes('BRP_probeSettings = [["BRP_face","""PersianHead_A3_01"""]];'),
        'a quoted value is escaped in the pair list');
    ok(/^BRP_face = "PersianHead_A3_01";$/m.test(pairs), 'the plain assignment keeps the value as stated');
    probeCopy(input, quoted, probe, [{ name: 'BRP_face', value: '"PersianHead_A3_01"' }]);
    ok(fs.existsSync(quoted), 'a copy with a quoted setting is written');
}

    // 14. `--seek` states the timecode the window starts at, in both forms.
{
    const spaced = parseArguments(['node', 's', 'r.pbo', '--seek', '200000']);
    equal(spaced.seek, 200000, 'the spaced form parses');
    equal(parseArguments(['node', 's', 'r.pbo', '--seek=1500']).seek, 1500, 'the joined form parses');
    equal(parseArguments(['node', 's', 'r.pbo']).seek, null, 'no --seek states no seek');
    equal(parseArguments(['node', 's', 'r.pbo', '--seek=0']).seek, 0, 'a seek of zero is a run from the start');
    equal(seekOf('  ' + 23500 + ' '), 23500, 'surrounding space is trimmed');

    const refuses = (text, what) => {
        checks += 1;
        assert.throws(() => seekOf(text), /./, what);
    };
    refuses('later', 'a timecode that is not a number is refused');
    refuses('', 'an empty timecode is refused');
    refuses('-1', 'a negative timecode is refused');
    refuses('1.5', 'a fractional timecode is refused');
    assert.throws(() => parseArguments(['node', 's', 'r.pbo', '--seek']), /not a number/,
        'a trailing --seek is refused');
    checks += 1;
}

    // 15. The seek row states the timecode, and a superseded seek cannot pass.
{
    const ended = 1000 + 119000;
    const seekReport = (change) => {
        const lines = [
            line('DRPROBE|limit|240|15|120|60|45', 500),
            line('DREWSKI_WARMUP|classes=3|anims=0|sounds=0|particles=2|ms=41', 950),
            line('DRPROBE|ready|1200|320000|6|0', 1000),
            line('DRPROBE|seek|200000|1', 1050),
            line('DRPROBE|seeked|200000|1', 9000),
            line('DRPROBE|step|t1|201000|60|5000', 10000),
            line('DRPROBE|step|t5|205000|60|60', 14000),
            line('DRPROBE|step|t10|210000|60|58', 19000),
            line('DRPROBE|end|320000|duration|1|1', ended),
            line('DRPROBE|stopping|duration|320000', ended)
        ];
        return change === undefined ? lines : change(lines);
    };
    const drop = (mark) => (lines) => lines.filter(entry => !entry.text.includes(mark));

    const passed = judge(parseLines(seekReport()), { seek: 200000 });
    equal(row(passed, 'seek').ok, true, 'a seek that landed on its generation passes');
    ok(/started at 200000 ms/.test(row(passed, 'seek').measured), 'the row states the timecode it started at');
    ok(/generation 1 to 1/.test(row(passed, 'seek').measured), 'the row states the generation it held');
    ok(passed.pass, 'a seek run reaches a pass');
    const clock = row(passed, 'clock');
    ok(/of the window at 200000 ms/.test(clock.expected), 'the clock row states the offset');
    ok(/from 201000 ms/.test(clock.measured), 'the clock row states the mark the window was weighed from');

    const unstated = judge(parseLines(seekReport()));
    equal(row(unstated, 'seek').ok, false, 'a seek the run did not ask for fails the row');
    ok(/UNSTATED SEEK/.test(row(unstated, 'seek').measured), 'the row names it an unstated seek');
    equal(unstated.code, 4, 'an unstated seek returns 4');

    const absent = judge(parseLines(seekReport(drop('DRPROBE|seek'))), { seek: 200000 });
    equal(row(absent, 'seek').ok, false, 'a stated seek with no seek mark fails');
    const unladed = judge(parseLines(seekReport(drop('DRPROBE|seeked'))), { seek: 200000 });
    equal(row(unladed, 'seek').ok, false, 'a seek that never landed fails');
    ok(/never landed/.test(row(unladed, 'seek').measured), 'the row states that it never landed');

    const superseeded = judge(parseLines(seekReport(lines => lines.map(entry => entry.text.includes('DRPROBE|seeked|')
        ? line('DRPROBE|seeked|200000|2', 9000)
        : entry))), { seek: 200000 });
    equal(row(superseeded, 'seek').ok, false, 'a seek landed on another generation fails');
    ok(/SUPERSEDED: asked on generation 1, landed on 2/.test(row(superseeded, 'seek').measured),
        'the row names the generation that superseded it');

    const later = judge(parseLines(seekReport(lines => lines.map(entry => entry.text.includes('DRPROBE|end|')
        ? line('DRPROBE|end|320000|duration|3|1', ended)
        : entry))), { seek: 200000 });
    equal(row(later, 'seek').ok, false, 'a seek superseded inside the window fails');
    ok(/SUPERSEDED IN THE WINDOW/.test(row(later, 'seek').measured),
        'the row states that the window ended on another generation');

    const early = judge(parseLines(seekReport(lines => lines.map(entry => entry.text.includes('DRPROBE|seeked|')
        ? line('DRPROBE|seeked|200000|1', 11000)
        : entry))), { seek: 200000 });
    equal(row(early, 'seek').ok, false, 'a mark taken before the seek fails');
    ok(/preceded the seek/.test(row(early, 'seek').measured), 'the row states that the window was not measured');

    const asked = judge(parseLines(seekReport()), { seek: 150000 });
    equal(row(asked, 'seek').ok, false, 'a window that started elsewhere fails');
    ok(/seeked to 200000 ms, not 150000 ms/.test(row(asked, 'seek').measured), 'the row names both timecodes');

    const noSeek = judge(parseLines(healthy()));
    equal(row(noSeek, 'seek').ok, true, 'a run with no seek states that it started at 0 ms');
    ok(/started at 0 ms/.test(row(noSeek, 'seek').measured), 'the row states the start of a run from zero');
}

    // 16. The bound follows the window, so a seek shortens it and a stated
    // bound below it is refused before any client starts.
{
    equal(boundFor(320000, 200000), 120 + LOAD_ALLOWANCE + RUN_SLACK, 'a seek bounds the window, not the replay');
    equal(boundFor(320000, 0), 320 + LOAD_ALLOWANCE + RUN_SLACK, 'a seek of zero bounds the whole replay');
    equal(boundFor(320000), 320 + LOAD_ALLOWANCE + RUN_SLACK, 'no seek bounds the whole replay');
    equal(boundFor(null, 200000), DEFAULT_TIMEOUT, 'a replay with no stated duration takes the default');
    equal(boundFor(320000, 400000), LOAD_ALLOWANCE + RUN_SLACK, 'a seek past the end leaves no window');

    const long = path.join(folder, 'seek.Farabad.pbo');
    savePbo(long, [
        member('init.sqf', Buffer.from('BRP_probe = true;\n')),
        member('replay\\manifest.sqf', Buffer.from('[1,"Farabad","Probe",612000,15000,42,[],[0,0,0],[]]'))
    ]);
    const window = 412;
    const refused = spawnSync(process.execPath, [script, long, '--seek', '200000', '--timeout', '100'], { encoding: 'utf8' });
    equal(refused.status, 2, 'a stated bound below the seek window is refused with 2');
    ok(new RegExp('at least ' + (window + LOAD_ALLOWANCE + RUN_SLACK) + ' s').test(refused.stderr),
        'the refusal states the bound the window needs');
    ok(/from 200000 ms/.test(refused.stderr), 'the refusal states the timecode the window starts at');

    const beyond = spawnSync(process.execPath, [script, long, '--seek', '700000'], { encoding: 'utf8' });
    equal(beyond.status, 2, 'a seek past the end is refused with 2');
    ok(/no window to measure/.test(beyond.stderr), 'a seek past the end is named');

    const narrow = spawnSync(process.execPath, [script, long, '--seek', '611500'], { encoding: 'utf8' });
    equal(narrow.status, 2, 'a window under a second is refused with 2');
    ok(/at least 1000 ms/.test(narrow.stderr), 'a narrow window is named');
}

    // 17. A seek reaches the copy's init.sqf as a statement of its own.
{
    const input = path.join(folder, 'seekcopy.Farabad.pbo');
    savePbo(input, [
        member('init.sqf', Buffer.from('[] spawn (compile "x");\n')),
        member('replay\\manifest.sqf', Buffer.from('[1,"Farabad","Probe",320000,15000,42,[],[0,0,0],[]]'))
    ]);
    const probe = path.join(__dirname, '..', '..', 'producer', 'runtime', 'replay', 'probe.sqf');
    const copy = path.join(folder, 'seekcopy-out.Farabad.pbo');
    probeCopy(input, copy, probe, [{ name: 'BRP_pool', value: 'false' }], false, 200000);
    const init = unpack(openPbo(copy).find(entry => entry.name.toLowerCase() === 'init.sqf')).toString('utf8');
    ok(/^BRP_probe = true;$/m.test(init), 'the probe gate is still stated');
    ok(/^BRP_probeSeek = 200000;$/m.test(init), 'the seek is stated on its own line');
    ok(init.indexOf('BRP_probeSeek') < init.indexOf('BRP_probeSettings'), 'the seek comes before the settings pairs');

    const plain = path.join(folder, 'seekcopy-none.Farabad.pbo');
    probeCopy(input, plain, probe, [], false);
    const plainInit = unpack(openPbo(plain).find(entry => entry.name.toLowerCase() === 'init.sqf')).toString('utf8');
    ok(!/BRP_probeSeek/.test(plainInit), 'a run with no seek states none');
}

    // 13. `--sound` launches with the device and the default keeps it off.
{
    equal(parseArguments(['node', 's', 'r.pbo']).sound, false, 'a run is silent unless it states --sound');
    equal(parseArguments(['node', 's', 'r.pbo', '--sound']).sound, true, '--sound is a sound run');
    equal(parseArguments(['node', 's', 'r.pbo', '--sound', '--set', 'BRP_pool=false']).settings,
        [{ name: 'BRP_pool', value: 'false' }], 'a sound run takes a setting beside it');
}

    // 14. `--server` takes a port, refuses the client-only options, and states
    // a rotation that starts the mission it staged.
{
    const base = parseArguments(['node', 's', 'r.pbo', '--server']);
    equal(base.server, true, '--server is a server run');
    equal(base.port, 0, 'a server run takes a free port unless one is stated');
    equal(parseArguments(['node', 's', 'r.pbo', '--server', '--port', '2310']).port, 2310,
        '--port states the port');
    equal(parseArguments(['node', 's', 'r.pbo', '--server', '--port=2400']).port, 2400,
        '--port= states the port');
    equal(parseArguments(['node', 's', 'r.pbo']).server, false, 'a plain run is a client run');
    assert.throws(() => parseArguments(['node', 's', 'r.pbo', '--port', '2310']), /--server/,
        'a port without the server mode is refused');
    assert.throws(() => parseArguments(['node', 's', 'r.pbo', '--server', '--capture']), /--capture/,
        'a capture without a client window is refused');
    assert.throws(() => parseArguments(['node', 's', 'r.pbo', '--server', '--port', '70000']), /--port/,
        'a port outside the range is refused');
    assert.throws(() => parseArguments(['node', 's', 'r.pbo', '--server', '--port', 'x']), /--port/,
        'a port that is not a number is refused');

    const cfg = serverConfig('ReplayProbe.Altis');
    ok(/template = "ReplayProbe\.Altis";/.test(cfg), 'the rotation names the staged mission');
    ok(/^BattlEye = 0;$/m.test(cfg), 'the run starts without BattlEye');
    ok(/^password = "";$/m.test(cfg), 'the run starts without a password');
}

    // 15. A headless report is weighed by the same rows, and a server that
    // holds control states so: no row is added, dropped or weakened.
{
    const headless = healthy();
    headless.splice(4, 0, line('DRPROBE|focus|1|1000', 1500));
    const client = judge(parseLines(healthy()));
    const server = judge(parseLines(headless));
    equal(server.rows.map(entry => entry.check), client.rows.map(entry => entry.check),
        'a headless run states the same rows in the same order');
    equal(server.pass, true, 'a healthy headless run passes');
    equal(row(server, 'control').ok, true, 'a headless run holds control');
    equal(row(server, 'replay end').ok, true, 'the end mark is weighed the same way');
    equal(row(judge(parseLines(healthy().slice(0, 4))), 'replay end').ok, false,
        'a report with no end mark still fails, server or client');
}

    // 16. A forced display is stated as two variables, and the run judges the hold.
{
    const stated = parseArguments(['node', 's', 'r.pbo', '--open-display', '60000']);
    equal(stated.openDisplay, 60000, '--open-display states the replay time');
    equal(stated.openFor, 10000, 'the display stays open for ten seconds unless stated');
    equal(parseArguments(['node', 's', 'r.pbo', '--open-display=60000', '--open-for=20000']).openFor, 20000,
        '--open-for states its own duration');

    let refused = '';
    try {
        parseArguments(['node', 's', 'r.pbo', '--open-for', '10000']);
    } catch (error) {
        refused = error.message;
    }
    ok(/needs --open-display/.test(refused), '--open-for without --open-display is refused');

    let zero = '';
    try {
        parseArguments(['node', 's', 'r.pbo', '--open-display', '0']);
    } catch (error) {
        zero = error.message;
    }
    ok(/above 0/.test(zero), 'a display opened for no time is refused');

    const forcedRecord = parseLines(healthy().concat([
        line('DRPROBE|display|0|49', 61900),
        line('DRPROBE|forced|60000|62000', 62100),
        line('DRPROBE|released|70012|73000', 73000)
    ]));
    ok(forcedRecord.forced !== null && forcedRecord.forced.replayMs === 60000, 'the forced mark parses');
    equal([forcedRecord.display.missing, forcedRecord.display.idd], [0, 49], 'the display mark parses');
    ok(forcedRecord.released !== null && forcedRecord.released.replayMs === 70012, 'the release mark parses');

    const good = judge(forcedRecord, {
        openDisplay: 60000, openFor: 20000,
        wedge: { held: [{ seconds: 10, by: 'interrupt display' }], timing: [55000, 75000] }
    });
    equal(row(good, 'wedge').ok, true, 'a hold that released and logged passes the row');
    equal(good.code, 0, 'a passing forced run exits 0');

    const stuck = judge(parseLines(healthy().concat([
        line('DRPROBE|forced|60000|62000', 62100),
        line('DRPROBE|released|60000|73000', 73000)
    ])), {
        openDisplay: 60000, openFor: 20000,
        wedge: { held: [{ seconds: 10, by: 'interrupt display' }], timing: [75000] }
    });
    equal(row(stuck, 'wedge').ok, false, 'a clock that never moved fails the row');
    equal(stuck.code, 6, 'a hold that never released exits 6');

    const silent = judge(forcedRecord, {
        openDisplay: 60000, openFor: 20000,
        wedge: { held: [], timing: [75000] }
    });
    equal(row(silent, 'wedge').ok, false, 'a hold with no line fails the row');
    equal(silent.code, 7, 'a hold that wrote no line exits 7');

    const noTiming = judge(forcedRecord, {
        openDisplay: 60000, openFor: 20000,
        wedge: { held: [{ seconds: 10, by: 'interrupt display' }], timing: [55000] }
    });
    equal(row(noTiming, 'wedge').ok, false, 'a profile that never resumed fails the row');
    equal(noTiming.code, 8, 'a hold the profile did not survive exits 8');

    const wrong = judge(parseLines(healthy().concat([
        line('DRPROBE|display|0|46', 61900),
        line('DRPROBE|forced|60000|62000', 62100),
        line('DRPROBE|released|70012|73000', 73000)
    ])), {
        openDisplay: 60000, openFor: 20000,
        wedge: { held: [{ seconds: 10, by: 'interrupt display' }], timing: [75000] }
    });
    equal(row(wrong, 'wedge').ok, false, 'a display that is not the interrupt display fails the row');
    equal(wrong.code, 9, 'a forced display that is not display 49 exits 9');

    const absent = judge(parseLines(healthy()), {
        openDisplay: 60000, openFor: 20000,
        wedge: { held: [], timing: [] }
    });
    equal(row(absent, 'wedge').ok, false, 'a run with no forced mark fails the row');
    equal(absent.code, 5, 'a forced display that never opened exits 5');
}

// 15. A backward jump is a seek, not a stall: the clock moved, so nothing is stuck.
{
    const jumped = parseLines(healthy().concat([
        line('DRPROBE|seek|60000|40000|back', 30000)
    ]));
    equal(jumped.jumps.length, 1, 'a backward jump parses');
    equal([jumped.jumps[0].from, jumped.jumps[0].to], [60000, 40000], 'the jump states both times');
    equal(jumped.seek, null, 'a backward jump is not read as a stated seek');

    const passed = judge(jumped);
    equal(row(passed, 'backward seek').ok, true, 'a run with a jump and no stall passes the row');
    equal(passed.code, 0, 'a backward seek passes');

    const stopped = judge(parseLines(healthy().concat([
        line('DRPROBE|safety|stall|40000', 31000)
    ])));
    equal(row(stopped, 'safety').ok, false, 'a clock that stops fails the safety row');
    equal(row(stopped, 'backward seek').ok, true, 'a stall with no jump is not excused by the new row');
    equal(stopped.code, 4, 'a stall without a backward jump still fails');

    const both = judge(parseLines(healthy().concat([
        line('DRPROBE|seek|60000|40000|back', 30000),
        line('DRPROBE|safety|stall|40000', 31000)
    ])));
    equal(row(both, 'backward seek').ok, false, 'a stall inside the stall window after a jump fails the row');
    equal(both.code, 4, 'a stall after a jump still fails the run');
}

// 16. A menu costs one long frame: it is stated, not silently dropped, and a
// gap outside the window still fails against the same ceiling.
{
    const withMarks = (steps) => parseLines(healthy().concat([
        line('DRPROBE|display|0|49', 61900),
        line('DRPROBE|forced|60000|62000', 62100),
        line('DRPROBE|released|69872|73000', 73000)
    ].concat(steps)));

    const inside = withMarks([line('DRPROBE|step|t60|60000|60|1408', 62200)]);
    const menu = judge(inside, {
        openDisplay: 60000, openFor: 20000,
        wedge: { held: [{ seconds: 10, by: 'interrupt display' }], timing: [75000] }
    });
    equal(row(menu, 'frame gap').ok, true, 'a long frame inside the forced window is weighed as menu building');
    equal(row(menu, 'frame gap').measured, '62 ms', 'the gap row states the worst frame outside the window');
    ok(/1 frame\(s\) inside the window, max 1408 ms, weighed as menu construction/.test(row(menu, 'wedge').measured),
        'the wedge row states the excluded frame count and its maximum');
    equal(row(menu, 'wedge').ok, true, 'the hold still passes with a menu frame inside the window');

    const outside = withMarks([line('DRPROBE|step|t30|30000|60|1408', 31000)]);
    const slow = judge(outside, {
        openDisplay: 60000, openFor: 20000,
        wedge: { held: [{ seconds: 10, by: 'interrupt display' }], timing: [75000] }
    });
    equal(row(slow, 'frame gap').ok, false, 'a long frame outside the window still fails the gap row');
    equal(row(slow, 'frame gap').measured, '1408 ms', 'the failing gap row states the frame it weighed');
}

    // 17. A headless run is weighed against its own frame ceiling, and the pair
    // comparison states the first sample that differs.
{
    const slow = healthy();
    slow[5] = line('DRPROBE|step|t5|5000|60|400', 6000);
    const headless = judge(parseLines(slow), { ceiling: 500, gapName: 'headless frame gap' });
    equal(row(headless, 'headless frame gap').ok, true, '400 ms holds a 500 ms headless ceiling');
    equal(row(headless, 'headless frame gap').expected, 'at most 500 ms after the first second',
        'the headless row states its own number');
    ok(headless.rows.every(entry => entry.check !== 'frame gap'),
        'a headless run states no client frame row');

    const client = judge(parseLines(slow));
    equal(row(client, 'frame gap').ok, false, 'the same 400 ms fails the client ceiling');
    equal(row(client, 'frame gap').expected, 'at most 250 ms after the first second',
        'the client ceiling is unchanged');

    const one = [{ t: 0, id: 0, pos: [1, 2, 3] }, { t: 1000, id: 0, pos: [1, 2, 3] }];
    const two = [{ t: 0, id: 0, pos: [1, 2, 3] }, { t: 1000, id: 0, pos: [1, 2, 4] }];
    equal(fidDifference(one, one), '', 'two identical sample sets state no difference');
    ok(/sample 1:/.test(fidDifference(one, two)), 'the first differing sample is named with its index');
    equal(pairRow('', 2).ok, true, 'an identical pair passes');
    equal(pairRow('', 0).ok, false, 'a pair with no samples cannot pass');
    equal(pairRow(fidDifference(one, two), 2).ok, false, 'a differing pair fails');
}

    // 17. A drift window is weighed as a whole: the ramp shows the replacement,
    // the end of the window shows the recorded vector back in place.
{
    const window = (readings) => {
        const lines = [line('TASK77|inject|setWind0|s=3', 1000)];
        readings.forEach((pair, index) => {
            lines.push(line('TASK77|wind|s=' + (3 + index) + '|[' + pair.join(',') + ',0]', 1000 + index * 1000));
        });
        return lines.map(entry => entry.text).join('\n');
    };
    const target = [1.591, 3.117];
    const ramp = driftJudgement(window([[1.592, 3.117], [1.124, 2.202], [0.655, 1.283], [1.002, 1.963],
        [1.471, 2.882], [1.441, 3.19]]), { drift: target });
    equal(ramp.ok, true, 'a ramp that comes back to the recorded vector passes');
    ok(ramp.worst >= 1.5, 'the ramp is measured as more than the floor');
    ok(ramp.end <= 0.5, 'the end of the window is inside the hold');

    const stuck = driftJudgement(window([[1.6, 3.1], [0.1, 0.1], [0.1, 0.1], [0.1, 0.1]]), { drift: target });
    equal(stuck.ok, false, 'a window that stays off the recorded vector fails');

    const nudge = driftJudgement(window([[1.592, 3.117], [1.4, 2.9], [1.3, 2.8], [1.4, 3.0]]), { drift: target });
    equal(nudge.ok, false, 'a window that never exceeds the floor fails: the injection was not seen');

    const absent = driftJudgement('TASK77|wind|s=3|[1,2,0]', { drift: target });
    equal(absent.ok, false, 'a report with no injection fails');
    equal(absent.line, false, 'the absence of the runtime line is stated');
    ok(/DREWSKI_ENV\|drift absent/.test(absent.measured), 'the measured text says the line was absent');

    const stated = driftJudgement(window([[1.592, 3.117], [0.6, 1.2], [1.5, 3.0]])
        + '\n"16:28:31 \"DREWSKI_ENV|drift=wind|applied=1.591,3.117|engine=0.647,1.089|count=1\""',
        { drift: target });
    equal(stated.line, true, 'the runtime drift line is noticed when it is present');
    equal(stated.corrections, 1, 'the row counts the correction the runtime wrote');
    ok(/, 1 correction,/.test(stated.measured), 'the row states one correction');
    const silent = driftJudgement(window([[1.592, 3.117], [0.6, 1.2], [1.5, 3.0]]), { drift: target });
    equal(silent.corrections, 0, 'a run with no runtime line counts no correction');
    ok(/, 0 corrections,/.test(silent.measured), 'a silent run is stated as 0 corrections');
    equal(driftOf('1.591,3.117').length, 2, 'a drift vector is two numbers');
    assert.throws(() => driftOf('1.5'), /--drift/, 'a drift vector of one number is refused');
}

    // 18. The correction line reports the first correction of an episode and is
    // throttled to one line per ten seconds. This mirrors the report block in
    // producer/runtime/replay/actors.sqf.
{
    const source = fs.readFileSync(path.join(__dirname, '..', '..', 'producer', 'runtime', 'replay', 'actors.sqf'), 'utf8');
    ok(source.includes('BRP_envReportDue=_now+10;'), 'the report block is throttled to ten seconds');
    ok(source.includes('BRP_envReportDue=_now+30;') === false, 'the thirty second report window is gone');
    ok(source.includes('BRP_envWindReport') === false, 'the proportional report gate is gone');
    ok(source.includes('if (!_drifted) then {BRP_envReported=false;};'), 'a quiet pass closes the episode');
    ok(/DREWSKI_ENV\|drift=%1\|applied=%2\|engine=%3\|gap=%4\|count=%5/.test(source),
        'the line states the recorded vector, the engine reading, the gap and the count');

    function watchdog() {
        const state = { due: 0, at: 0, count: 0, reported: false };
        return (at, replaced) => {
            if (!replaced) {
                state.reported = false;
                return null;
            }
            if (state.reported || at < state.due) return null;
            state.reported = true;
            state.due = at + 10;
            state.count += 1;
            const gap = state.at > 0 ? Math.round(at - state.at) : 0;
            state.at = at;
            return { at, gap, count: state.count };
        };
    }

    const once = watchdog();
    equal(once(1, true), { at: 1, gap: 0, count: 1 }, 'a single replacement reports once');
    equal(once(2, true), null, 'the same episode does not report again');
    equal(once(3, false), null, 'a quiet pass closes the episode without a line');

    const later = watchdog();
    later(1, true);
    later(2, false);
    const second = later(12, true);
    equal(second.count, 2, 'a replacement after the episode closed reports again');
    equal(second.gap, 11, 'the line states the eleven seconds since the last one');

    const repeated = watchdog();
    repeated(1, true);
    repeated(2, false);
    equal(repeated(3, true), null, 'a replacement two seconds later is throttled out');
    equal(repeated(12, true).count, 2, 'the throttle releases after ten seconds');

    const quiet = watchdog();
    const nothing = [];
    for (let at = 1; at <= 20; at += 1) nothing.push(quiet(at, false));
    equal(nothing.filter(line => line !== null).length, 0, 'no replacement reports nothing');
}

fs.rmSync(folder, { recursive: true, force: true });
console.log('probe-replay test: ' + checks + ' checks passed');
