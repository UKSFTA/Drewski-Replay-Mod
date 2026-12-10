'use strict';

// Writes the two computed viewer addon sources for HEMTT. The legacy PBO
// writer stays for one release so the old artefact can be compared.
// HEMTT hooks cannot run Node, so this is a maintainer step before a build.

const fs = require('node:fs');
const path = require('node:path');
const { writePbo } = require('../producer/bake/lib/formats.cjs');
const reader = require('./addon-source/reader.cjs');
const seats = require('./addon-source/seats.cjs');

const addons = path.join(__dirname, '..', 'addons');

function checkGame(base) {
    if (!fs.existsSync(path.join(base, 'Heli', 'Addons', 'cargoposes_f_heli.pbo'))) {
        throw new Error('Choose the Arma 3 installation that contains Heli/Addons/cargoposes_f_heli.pbo.');
    }
    return path.resolve(base);
}

function replace(name, entries) {
    const directory = path.join(addons, name);
    if (path.basename(path.dirname(directory)) !== 'addons') {
        throw new Error('Refusing to replace ' + directory);
    }
    fs.rmSync(directory, { recursive: true, force: true });
    fs.mkdirSync(directory, { recursive: true });
    fs.writeFileSync(path.join(directory, '$PBOPREFIX$'), name);
    // The released addons keep their historical PBO prefix, which does not
    // follow the project prefix.
    fs.writeFileSync(path.join(directory, 'addon.toml'), [
        'ignore_pboprefix = true',
        '',
    ].join('\n'));
    for (const [file, data] of entries) {
        const target = path.join(directory, file);
        fs.mkdirSync(path.dirname(target), { recursive: true });
        // The legacy PBO bytes are kept as released; HEMTT wants a final newline.
        const text = /\.(cpp|xml|hpp|sqf)$/i.test(file) && data[data.length - 1] !== 0x0a;
        fs.writeFileSync(target, text ? Buffer.concat([data, Buffer.from('\n')]) : data);
    }
}

function generate(base) {
    replace('dr_portable', reader.assets());
    replace('dr364seats', seats.assets(base));
    console.log('Generated the HEMTT addon sources in ' + addons);
}

function legacy(base, output) {
    const destination = path.resolve(output);
    if (fs.existsSync(destination)) throw new Error('Choose a fresh output directory.');
    fs.mkdirSync(destination, { recursive: true });
    reader.build(destination);
    seats.build(base, destination);
    const goggles = fs.readFileSync(path.join(addons, 'br103_goggles', 'config.cpp'));
    fs.writeFileSync(path.join(destination, 'addons', 'br103_goggles.pbo'), writePbo([['config.cpp', goggles]], 'br103_goggles'), { flag: 'wx' });
    fs.copyFileSync(path.join(__dirname, '..', 'mod.cpp'), path.join(destination, 'mod.cpp'));
    console.log('Built the legacy viewer payload at ' + destination);
}

function main(argv) {
    let game = null, output = null;
    for (let i = 0; i < argv.length; i++) {
        if (argv[i] === '--legacy-pbo') {
            if (!argv[i + 1]) throw new Error('--legacy-pbo needs an output directory.');
            output = argv[++i];
        } else if (game === null) {
            game = argv[i];
        } else {
            throw new Error('Unexpected argument: ' + argv[i]);
        }
    }
    if (!game) throw new Error('Usage: node viewer/generate-hemtt.cjs "<Arma 3 folder>" [--legacy-pbo "<new output folder>"]');
    const base = checkGame(game);
    generate(base);
    if (output) legacy(base, output);
}

if (require.main === module) {
    try { main(process.argv.slice(2)); }
    catch (error) { console.error(error.message); process.exitCode = 1; }
}
