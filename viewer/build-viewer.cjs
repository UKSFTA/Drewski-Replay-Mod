'use strict';

// Maintainer build. Spectators use the signed download.
const fs = require('node:fs');
const path = require('node:path');
const { writePbo } = require('../producer/bake/lib/formats.cjs');
const reader = require('./addon-source/reader.cjs');
const seats = require('./addon-source/seats.cjs');

function build(game, output) {
    const base = path.resolve(game);
    if (!fs.existsSync(path.join(base, 'Heli', 'Addons', 'cargoposes_f_heli.pbo'))) {
        throw new Error('Choose the Arma 3 installation that contains Heli/Addons/cargoposes_f_heli.pbo.');
    }
    const destination = path.resolve(output);
    if (fs.existsSync(destination)) throw new Error('Choose a fresh output directory.');
    fs.mkdirSync(path.dirname(destination), { recursive: true });
    const stage = fs.mkdtempSync(path.join(path.dirname(destination), '.viewer-build-'));
    try {
        reader.build(stage);
        seats.build(base, stage);
        const config = fs.readFileSync(path.join(__dirname, '..', 'addons', 'br103_goggles', 'config.cpp'));
        const goggles = writePbo([['config.cpp', config]], 'br103_goggles');
        fs.writeFileSync(path.join(stage, 'addons', 'br103_goggles.pbo'), goggles, { flag: 'wx' });
        fs.copyFileSync(path.join(__dirname, '..', 'mod.cpp'), path.join(stage, 'mod.cpp'));
        fs.renameSync(stage, destination);
        console.log('Built unsigned viewer at ' + destination);
    } finally {
        if (fs.existsSync(stage)) {
            const scratch = fs.realpathSync(stage);
            const parent = fs.realpathSync(path.dirname(destination));
            if (path.dirname(scratch) !== parent || !/^\.viewer-build-[a-z0-9]{6}$/i.test(path.basename(scratch))) {
                throw new Error('Unexpected staging directory. Inspect it before cleanup.');
            }
            fs.rmSync(scratch, { recursive: true, force: true });
        }
    }
}

if (require.main === module) {
    const [game, output] = process.argv.slice(2);
    if (!game || !output) {
        console.error('Usage: node build-viewer.cjs "Arma 3 folder" "new output folder"');
        process.exitCode = 1;
    } else {
        try { build(game, output); }
        catch (error) { console.error(error.message); process.exitCode = 1; }
    }
}
