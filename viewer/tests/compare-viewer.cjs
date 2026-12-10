'use strict';

// Compares the HEMTT addon output with the legacy viewer payload for one
// release. Both sides are unpacked with HEMTT: the legacy writer uses PBO
// compression that the local mission reader does not accept, and the HEMTT
// PBOs carry a properties block.
//
// Usage: node viewer/tests/compare-viewer.cjs <legacy-dir> <.hemttout/build>

const assert = require('node:assert/strict');
const { execFileSync } = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const hemtt = process.env.HEMTT || 'hemtt';
// Expected PBO prefix per addon. `br103_goggles` moved from the flat legacy
// prefix to the project path so the addon needs no `ignore_pboprefix` exception;
// it holds a single config and nothing references its files. The other two keep
// their flat prefixes, because replays reference \dr364seats\p<n>.rtm.
const addons = {
    br103_goggles: 'dr\\addons\\br103_goggles',
    dr_portable: 'dr_portable',
    dr364seats: 'dr364seats',
};
const repository = path.resolve(__dirname, '..', '..');
const metadata = new Set(['$PBOPREFIX$', 'properties.txt']);

function run(args) {
    return execFileSync(hemtt, args, { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] });
}

function entries(directory, prefix = '') {
    const found = [];
    for (const entry of fs.readdirSync(directory, { withFileTypes: true })) {
        const name = prefix ? prefix + '/' + entry.name : entry.name;
        if (entry.isDirectory()) found.push(...entries(path.join(directory, entry.name), name));
        else found.push(name);
    }
    return found.sort();
}

// Rapified members are renamed here so both sides compare the same member set.
function unpack(pbo, directory) {
    fs.mkdirSync(path.dirname(directory), { recursive: true });
    run(['utils', 'pbo', 'unpack', pbo, directory]);
    const files = new Map();
    for (const name of entries(directory)) {
        if (metadata.has(name)) continue;
        const file = path.join(directory, name);
        if (name === 'config.bin') {
            const output = path.join(directory, 'config.derapified.cpp');
            run(['utils', 'config', 'derapify', file, output]);
            files.set('config.cpp', fs.readFileSync(output));
        } else if (name === 'stringtable.bin') {
            files.set('stringtable.xml', fs.readFileSync(file));
        } else {
            files.set(name, fs.readFileSync(file));
        }
    }
    const prefixFile = path.join(directory, '$PBOPREFIX$');
    const prefix = fs.existsSync(prefixFile) ? fs.readFileSync(prefixFile, 'utf8').trim() : '';
    return { files, prefix };
}

// The generator adds the final newline that lint FNL requires; the legacy PBO
// keeps the builder bytes, so one trailing newline is not a difference.
function trimFinalNewline(data) {
    return data.length && data[data.length - 1] === 0x0a ? data.subarray(0, data.length - 1) : data;
}

function classNames(bytes) {
    return [...new Set([...bytes.toString('utf8').matchAll(/\bclass\s+([A-Za-z_][A-Za-z0-9_]*)/g)].map(match => match[1]))].sort();
}

// Rapified stringtables keep the key text, so one pattern reads both forms.
function stringtableKeys(bytes) {
    return [...new Set([...bytes.toString('latin1').matchAll(/STR_[A-Za-z0-9_]+/g)].map(match => match[0]))].sort();
}

function compare(addon, legacyDirectory, buildDirectory, scratch) {
    const legacyPbo = path.join(legacyDirectory, 'addons', addon + '.pbo');
    const buildPbo = path.join(buildDirectory, 'addons', 'dr_' + addon + '.pbo');
    assert.ok(fs.existsSync(legacyPbo), 'Missing legacy addon: ' + legacyPbo);
    assert.ok(fs.existsSync(buildPbo), 'Missing HEMTT addon: ' + buildPbo);

    const legacy = unpack(legacyPbo, path.join(scratch, 'legacy-' + addon));
    const built = unpack(buildPbo, path.join(scratch, 'build-' + addon));

    assert.equal(built.prefix, addons[addon], addon + ': PBO prefix differs from the expected value');
    assert.deepEqual([...built.files.keys()].sort(), [...legacy.files.keys()].sort(), addon + ': member set differs');

    for (const [name, data] of legacy.files) {
        if (name === 'config.cpp') {
            assert.deepEqual(classNames(built.files.get(name)), classNames(data), addon + ': class set differs');
        } else if (name === 'stringtable.xml') {
            assert.deepEqual(stringtableKeys(built.files.get(name)), stringtableKeys(data), addon + ': stringtable key set differs');
        } else {
            assert.ok(data.equals(built.files.get(name)), addon + ': member ' + name + ' differs');
        }
    }

    const source = fs.readFileSync(path.join(repository, 'addons', addon, 'config.cpp'));
    assert.ok(
        trimFinalNewline(source).equals(trimFinalNewline(legacy.files.get('config.cpp'))),
        addon + ': legacy config.cpp differs from addons/' + addon + '/config.cpp',
    );

    return {
        prefix: built.prefix,
        members: built.files.size,
        classes: classNames(built.files.get('config.cpp')).length,
        keys: built.files.has('stringtable.xml') ? stringtableKeys(built.files.get('stringtable.xml')).length : 0,
    };
}

function main(argv) {
    const [legacyDirectory, buildDirectory] = argv;
    if (!legacyDirectory || !buildDirectory) {
        throw new Error('Usage: node viewer/tests/compare-viewer.cjs <legacy-dir> <.hemttout/build>');
    }
    const builtPbos = fs.readdirSync(path.join(buildDirectory, 'addons')).filter(name => name.endsWith('.pbo')).sort();
    assert.deepEqual(builtPbos, Object.keys(addons).map(name => 'dr_' + name + '.pbo').sort(), 'HEMTT addon set differs from the legacy addon set');
    assert.ok(
        fs.readFileSync(path.join(buildDirectory, 'mod.cpp')).equals(fs.readFileSync(path.join(legacyDirectory, 'mod.cpp'))),
        'mod.cpp differs',
    );

    const scratch = fs.mkdtempSync(path.join(os.tmpdir(), 'viewer-compare-'));
    try {
        for (const addon of Object.keys(addons)) {
            const summary = compare(addon, legacyDirectory, buildDirectory, scratch);
            console.log(addon + ': prefix=' + summary.prefix + ' members=' + summary.members
                + ' classes=' + summary.classes + ' keys=' + summary.keys);
        }
        console.log('The HEMTT output matches the legacy viewer build.');
    } finally {
        fs.rmSync(scratch, { recursive: true, force: true });
    }
}

if (require.main === module) {
    try { main(process.argv.slice(2)); }
    catch (error) { console.error(error.message); process.exitCode = 1; }
}
