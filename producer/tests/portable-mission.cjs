'use strict';
// Mission addOns shapes. The shipped template names only addons that exist, and
// a recorded archive that still names the third-party banks rewrites to the
// same bytes as an earlier export. No game install and no PowerShell are needed.
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const assert = require('node:assert/strict');
const {member} = require('../portable/lib/pbo-runtime.cjs');
const {discover, rewriteAddons} = require('../portable/lib/sources.cjs');
const root = path.resolve(__dirname, '..', '..');

let cases = 0;
const failures = [];
function test(name, body) {
    cases++;
    try { body(); } catch (error) { failures.push(name + ': ' + error.message); }
}

const TEMPLATE = [
    'version=12;',
    'class Mission {',
    ' addOns[]={"A3_Characters_F_BLUFOR","DRPortableDirect"}; addOnsAuto[]={"A3_Characters_F_BLUFOR"}; randomSeed=123456;',
    ' class Intel { briefingName="REPLAY_TITLE"; overviewText="Local recorded actor playback"; year=2035; month=6; day=15; hour=12; minute=0; };',
    ' class Groups { items=1; class Item0 { side="WEST"; class Vehicles { items=1; class Item0 {',
    '  position[]={100,0,100}; azimut=0; id=0; side="WEST"; vehicle="B_Soldier_F";',
    '  player="PLAYER COMMANDER"; leader=1; skill=0.6;',
    ' }; }; }; };',
    '};',
    'class Intro {}; class OutroWin {}; class OutroLoose {};',
    '',
    ''
].join('\n');

// An archive recorded against the current converter banks.
const ARCHIVE = [
    'version=12;',
    'class Mission {',
    ' addOns[]={"A3_Characters_F_BLUFOR","BR103_Goggles","BR117Core","BR116Layer","dr365b0"}; addOnsAuto[]={"A3_Characters_F_BLUFOR"}; randomSeed=123456;',
    '};',
    ''
].join('\n');

// An archive recorded against the first converter release, which carried no
// numbered body bank.
const CLASSIC = ARCHIVE.replace(',"dr365b0"', '');

const EXPORTED = ' addOns[]={"A3_Characters_F_BLUFOR","DRPortableDirect"};';

function bankDir(ids) {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'DrewskiReplayMissionTest-'));
    for (const id of ids) fs.writeFileSync(path.join(dir, id + '.pbo'), '');
    return dir;
}

test('the shipped template names only addons that exist', () => {
    const file = fs.readFileSync(path.join(root, 'producer', 'runtime', 'mission.sqm'), 'utf8');
    assert.equal(file, TEMPLATE);
    assert(file.includes('"A3_Characters_F_BLUFOR"') && file.includes('"DRPortableDirect"'));
});

test('the modern template passes through byte for byte', () => {
    assert.equal(rewriteAddons(TEMPLATE, false), TEMPLATE);
    assert.equal(rewriteAddons(TEMPLATE, true), TEMPLATE);
});

test('a recorded archive rewrites to the shipped addon list', () => {
    const out = rewriteAddons(ARCHIVE, false);
    assert.equal(out, ARCHIVE.replace(' addOns[]={"A3_Characters_F_BLUFOR","BR103_Goggles","BR117Core","BR116Layer","dr365b0"};', EXPORTED));
});

test('a classic archive rewrites to the same shipped addon list', () => {
    const out = rewriteAddons(CLASSIC, true);
    assert.equal(out, CLASSIC.replace(' addOns[]={"A3_Characters_F_BLUFOR","BR103_Goggles","BR117Core","BR116Layer"};', EXPORTED));
});

test('a mission with no recognized shape is refused', () => {
    assert.throws(() => rewriteAddons(' addOns[]={"A3_Characters_F_BLUFOR"};', false), /Unrecognized mission addon list/);
});

test('discover keeps the archive bank ids and recognises the shipped template', () => {
    const current = bankDir(['dr365b0']);
    const classic = bankDir(['br117core']);
    try {
        assert.deepEqual(discover(path.join(current, 'a.pbo'), current, [member('mission.sqm', ARCHIVE)]), {id: 'dr365b0', file: path.join(current, 'dr365b0.pbo'), legacy: false});
        assert.deepEqual(discover(path.join(classic, 'a.pbo'), classic, [member('mission.sqm', CLASSIC)]), {id: 'br117core', file: path.join(classic, 'br117core.pbo'), legacy: true});
        assert.throws(() => discover(path.join(current, 'a.pbo'), current, [member('mission.sqm', TEMPLATE)]),
            error => error.code === 'OTHER_LAYOUT' && /already names DRPortableDirect/.test(error.message));
    } finally {
        for (const dir of [current, classic]) fs.rmSync(dir, {recursive: true, force: true});
    }
});

if (failures.length) {
    for (const failure of failures) console.error('FAIL: ' + failure);
    console.error(cases - failures.length + ' of ' + cases + ' cases passed.');
    process.exit(1);
}
console.log('PASS: ' + cases + ' mission addOns cases passed.');
