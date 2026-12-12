'use strict';
// The headless bootstrap compiles a subset of the viewer runtime. A function
// that the subset calls but only a skipped file defines is an undefined
// variable at the call, and SQF aborts the running script. This gate reads the
// compile list of replay\headless.sqf and fails on every such name.
// It reads names only. It does not prove a stub correct, and it cannot see a
// name that is built at run time by format or by execVM.
// Usage: node validation/check-headless-calls.cjs [--runtime <dir>]

const fs = require('node:fs');
const path = require('node:path');

const ROOT = path.join(__dirname, '..');
const DEFAULT_RUNTIME = 'producer/runtime';
const BOOTSTRAP = path.join('replay', 'headless.sqf');
// One name shape covers every function family the runtime uses: BRP_fnc_,
// BR102_fnc_, BRV4_fnc_, DRM362_fnc_ and the rest.
const FUNCTION = /^[A-Za-z][A-Za-z0-9]*_fnc_[A-Za-z0-9_]+$/;

// A call needs a bare name after it. `call (something)` and `call _local` are
// not names this gate can resolve, and a local name is not shared state.
const CALL = /(?:^|[^A-Za-z0-9_])(?:call|spawn)\s+([A-Za-z][A-Za-z0-9_]*)/g;
const DEFINITION = /(?:^|[;{}]|then\s*\{?)\s*([A-Za-z][A-Za-z0-9_]*)\s*=(?!=)/g;
const COMPILED = /preprocessFileLineNumbers\s+"([^"]+)"/g;

// SQF comments are stripped before a name is read, so a commented call cannot
// pass and a commented assignment cannot define. A doubled quote is an escaped
// quote inside a string and does not end it.
function stripComments(source) {
    let out = '';
    let index = 0;
    let inString = false;
    while (index < source.length) {
        const two = source.slice(index, index + 2);
        if (inString) {
            if (two === '""') {
                out += two;
                index += 2;
                continue;
            }
            if (source[index] === '"') inString = false;
            out += source[index];
            index += 1;
            continue;
        }
        if (source[index] === '"') {
            inString = true;
            out += source[index];
            index += 1;
            continue;
        }
        if (two === '//') {
            while (index < source.length && source[index] !== '\n') index += 1;
            continue;
        }
        if (two === '/*') {
            const end = source.indexOf('*/', index + 2);
            index = end < 0 ? source.length : end + 2;
            continue;
        }
        out += source[index];
        index += 1;
    }
    return out;
}

function names(source, pattern) {
    const found = [];
    const clean = stripComments(source);
    const lines = clean.split('\n');
    for (let line = 0; line < lines.length; line += 1) {
        pattern.lastIndex = 0;
        let match = pattern.exec(lines[line]);
        while (match !== null) {
            const name = match[1];
            if (FUNCTION.test(name)) found.push({ name, line: line + 1, text: lines[line].trim() });
            match = pattern.exec(lines[line]);
        }
    }
    return found;
}

function compiledFiles(bootstrapSource) {
    const found = [];
    const clean = stripComments(bootstrapSource);
    COMPILED.lastIndex = 0;
    let match = COMPILED.exec(clean);
    while (match !== null) {
        found.push(match[1].replace(/\\/g, '/'));
        match = COMPILED.exec(clean);
    }
    return found;
}

// A definition is an assignment to the name. The file is the namespace, so the
// name is defined for every file in the set, in the order the set compiles.
function inspect(runtime) {
    const bootstrap = fs.readFileSync(path.join(runtime, BOOTSTRAP), 'utf8');
    const files = compiledFiles(bootstrap);
    const missing = [];
    const defined = new Set();
    const stubs = new Set();
    const called = [];
    const searched = [BOOTSTRAP, ...files];
    for (const relative of searched) {
        const file = path.join(runtime, relative);
        if (!fs.existsSync(file)) {
            missing.push({ file: relative, name: null, line: null });
            continue;
        }
        const source = fs.readFileSync(file, 'utf8');
        for (const item of names(source, DEFINITION)) {
            defined.add(item.name);
            if (relative === BOOTSTRAP) stubs.add(item.name);
        }
        for (const item of names(source, CALL)) called.push({ ...item, file: relative });
    }
    // One line can call the same name twice, and a name is one finding.
    const seen = new Set();
    for (const item of called) {
        if (!item.name.includes('_fnc_')) continue;
        if (defined.has(item.name)) continue;
        const key = item.file + ':' + item.line + ':' + item.name;
        if (seen.has(key)) continue;
        seen.add(key);
        missing.push({ file: item.file, name: item.name, line: item.line, text: item.text });
    }
    return { files, defined, stubs, called, missing };
}

function main(argv) {
    const flag = argv.indexOf('--runtime');
    const runtime = path.resolve(ROOT, flag >= 0 ? argv[flag + 1] : DEFAULT_RUNTIME);
    if (!fs.existsSync(path.join(runtime, BOOTSTRAP))) {
        process.stderr.write('No headless bootstrap at ' + path.join(runtime, BOOTSTRAP) + '\n');
        return 2;
    }
    const result = inspect(runtime);
    const unreadable = result.missing.filter(item => item.name === null);
    if (unreadable.length > 0) {
        for (const item of unreadable) process.stderr.write('A compiled file is absent: ' + item.file + '\n');
        return 2;
    }
    for (const item of result.missing) {
        process.stdout.write(item.file + ':' + item.line + ' calls ' + item.name + ', and no compiled file defines it\n');
    }
    process.stdout.write('Compiled files: ' + result.files.length + '. Names defined: ' + result.defined.size
        + ' (' + result.stubs.size + ' in the bootstrap). Names called: ' + result.called.length + '.\n');
    if (result.missing.length > 0) {
        process.stdout.write('Result: FAIL. ' + result.missing.length + ' call(s) reach an undefined name.\n');
        return 1;
    }
    process.stdout.write('Result: PASS\n');
    return 0;
}

module.exports = { inspect, compiledFiles, stripComments, names, main };

if (require.main === module) process.exitCode = main(process.argv.slice(2));
