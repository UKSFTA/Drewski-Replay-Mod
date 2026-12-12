'use strict';
// Compile the replay runtime through HEMTT's SQF compiler and linter.
// The runtime lives in producer/runtime and ships inside each replay PBO, so
// `hemtt check` never sees it from the addons it builds. This gate copies the
// files into a temporary addon, runs the checker, then removes the addon.
// It reads syntax only. It does not check types, command signatures or gameplay.
// The compiler runs over the whole project, so a fault in another addon also
// fails this gate.
// Usage: node validation/check-runtime-sqf.cjs [--hemtt <path>]

const fs = require('node:fs');
const path = require('node:path');
const { spawnSync } = require('node:child_process');

const ROOT = path.join(__dirname, '..');
const ADDON = 'zz_runtime_check';
const ADDON_DIR = path.join(ROOT, 'addons', ADDON);
const PBO_PREFIX = 'dr\\addons\\' + ADDON;
const ALLOWLIST = path.join(__dirname, 'runtime-sqf-allowlist.json');
const SOURCES = ['producer/runtime', 'producer/runtime/replay'];

// HEMTT writes one block per finding, then indented source context.
const FINDING = /^(help|warning|error)\[([A-Za-z0-9-]+)\]: (.*)$/;
const POSITION = /^\s*\u250c\u2500\s+(.+?):(\d+):(\d+)\s*$/;
const FILE_ONLY = /File `([^`]+)`/;

function runtimeFiles() {
    const found = [];
    for (const rel of SOURCES) {
        const dir = path.join(ROOT, rel);
        let names;
        try {
            names = fs.readdirSync(dir);
        } catch {
            continue;
        }
        for (const name of names.sort()) {
            if (!name.endsWith('.sqf')) continue;
            found.push({ source: rel + '/' + name, name });
        }
    }
    return found;
}

// The copied files share one folder, so a duplicate name would hide a file.
function duplicateNames(files) {
    const seen = new Map();
    const duplicates = [];
    for (const file of files) {
        if (seen.has(file.name)) duplicates.push(file.name);
        seen.set(file.name, file.source);
    }
    return duplicates;
}

function normalisePath(raw, sources) {
    const clean = raw.replace(/^\/+/, '').replace(/\\/g, '/');
    const prefix = 'addons/' + ADDON + '/';
    if (!clean.startsWith(prefix)) return clean;
    const name = clean.slice(prefix.length);
    return sources.get(name) || clean;
}

function parseOutput(text, sources) {
    const findings = [];
    let current = null;
    for (const line of text.split(/\r?\n/)) {
        const start = FINDING.exec(line);
        if (start) {
            const message = start[3].trim();
            // A file-level finding names its file in the message, not in a position line.
            const named = FILE_ONLY.exec(message);
            current = {
                severity: start[1],
                code: start[2],
                message,
                file: named ? normalisePath(named[1], sources) : null,
                line: null,
                column: null,
            };
            findings.push(current);
            continue;
        }
        if (!current || current.file) continue;
        const position = POSITION.exec(line);
        if (position) {
            current.file = normalisePath(position[1], sources);
            current.line = Number(position[2]);
            current.column = Number(position[3]);
        }
    }
    return findings;
}

function allowlistKey(finding) {
    return finding.code + '|' + finding.file + '|' + (finding.line === null ? '-' : finding.line);
}

function loadAllowlist(file) {
    let parsed;
    try {
        parsed = JSON.parse(fs.readFileSync(file, 'utf8'));
    } catch (error) {
        return { error: 'Cannot read the allowlist ' + file + ': ' + error.message };
    }
    const entries = Array.isArray(parsed.findings) ? parsed.findings : null;
    if (!entries) return { error: 'The allowlist needs a findings array: ' + file };
    const invalid = entries.filter(entry => !entry || !entry.code || !entry.file || !entry.reason);
    if (invalid.length > 0) {
        return { error: 'Every allowlist entry needs a code, a file and a reason, and ' + invalid.length + ' do not: ' + file };
    }
    for (const entry of entries) {
        if (entry.line !== undefined && entry.line !== null && !Number.isInteger(entry.line)) {
            return { error: 'Allowlist line must be a whole number or null: ' + entry.code + ' ' + entry.file };
        }
        if (entry.line === undefined) entry.line = null;
    }
    return { entries };
}

function evaluate(findings, entries) {
    const allowed = new Map(entries.map(entry => [allowlistKey(entry), entry]));
    const used = new Set();
    const accepted = [];
    const unlisted = [];
    for (const finding of findings) {
        const key = allowlistKey(finding);
        if (allowed.has(key)) {
            used.add(key);
            accepted.push({ finding, reason: allowed.get(key).reason });
        } else if (finding.severity === 'error') {
            unlisted.push(finding);
        }
    }
    const stale = entries.filter(entry => !used.has(allowlistKey(entry)));
    return { accepted, unlisted, stale };
}

function countBy(findings, field) {
    const counts = new Map();
    for (const finding of findings) counts.set(finding[field], (counts.get(finding[field]) || 0) + 1);
    return [...counts.entries()].sort((a, b) => b[1] - a[1] || String(a[0]).localeCompare(String(b[0])));
}

function describe(finding) {
    const at = finding.file + (finding.line === null ? '' : ':' + finding.line);
    return finding.severity + '[' + finding.code + '] ' + at + ' ' + finding.message;
}

function summarise({ fileCount, version, findings, result }) {
    const bySeverity = { error: [], warning: [], help: [] };
    for (const finding of findings) {
        if (bySeverity[finding.severity]) bySeverity[finding.severity].push(finding);
    }
    const out = [];
    out.push('Runtime SQF gate: ' + fileCount + ' files through ' + (version || 'HEMTT'));
    for (const severity of ['error', 'warning', 'help']) {
        const list = bySeverity[severity];
        const codes = countBy(list, 'code').map(([code, count]) => code + ' ' + count).join(', ');
        out.push('  ' + severity.padEnd(7) + ' ' + String(list.length).padStart(4) + (codes ? '   ' + codes : ''));
    }
    if (result.accepted.length > 0) {
        out.push('');
        out.push('Accepted by validation/runtime-sqf-allowlist.json:');
        for (const item of result.accepted) {
            out.push('  ' + describe(item.finding));
            out.push('    reason: ' + item.reason);
        }
    }
    if (result.stale.length > 0) {
        out.push('');
        out.push('Stale allowlist entries, keep or remove them by hand:');
        for (const entry of result.stale) {
            out.push('  ' + entry.code + ' ' + entry.file + (entry.line === null ? '' : ':' + entry.line));
        }
    }
    out.push('');
    if (result.unlisted.length > 0) {
        out.push('Unlisted errors, ' + result.unlisted.length + ':');
        for (const finding of result.unlisted) out.push('  ' + describe(finding));
        out.push('Result: FAIL');
    } else {
        out.push('Result: PASS (0 unlisted errors, ' + result.accepted.length + ' accepted)');
    }
    return out.join('\n');
}

// A compiler that fails without printing a finding has told us nothing useful.
function compilerFailure(findings, status) {
    return status !== 0 && findings.length === 0;
}

function hemttVersion(command) {
    const probe = spawnSync(command, ['--version'], { encoding: 'utf8' });
    if (probe.error && probe.error.code === 'ENOENT') return { missing: true };
    if (probe.error) return { error: probe.error.message };
    const text = ((probe.stdout || '') + (probe.stderr || '')).trim();
    return { version: text === '' ? command : text.split(/\r?\n/)[0] };
}

function removeAddon() {
    fs.rmSync(ADDON_DIR, { recursive: true, force: true });
}

function run(command) {
    const missing = hemttVersion(command);
    if (missing.missing) {
        process.stderr.write('Cannot run the runtime SQF gate: hemtt is not on the PATH.\n');
        process.stderr.write('Install HEMTT 1.24 or later and put `hemtt` on the PATH.\n');
        return 3;
    }
    if (missing.error) {
        process.stderr.write('Cannot run hemtt: ' + missing.error + '\n');
        return 2;
    }
    const files = runtimeFiles();
    if (files.length === 0) {
        process.stderr.write('No runtime SQF found under ' + SOURCES.join(' or ') + '.\n');
        return 2;
    }
    const duplicates = duplicateNames(files);
    if (duplicates.length > 0) {
        process.stderr.write('Two runtime files share a name, so the temporary addon cannot hold both: ' + duplicates.join(', ') + '\n');
        return 2;
    }
    if (fs.existsSync(ADDON_DIR)) {
        process.stderr.write('The temporary addon already exists: ' + ADDON_DIR + '\n');
        process.stderr.write('A previous run did not finish. Remove that folder and run again.\n');
        return 2;
    }
    const allowlist = loadAllowlist(ALLOWLIST);
    if (allowlist.error) {
        process.stderr.write(allowlist.error + '\n');
        return 2;
    }

    // An interrupted run must not leave the temporary addon behind.
    const onSignal = signal => {
        removeAddon();
        process.exit(signal === 'SIGINT' ? 130 : 143);
    };
    process.once('SIGINT', onSignal);
    process.once('SIGTERM', onSignal);
    try {
        fs.mkdirSync(ADDON_DIR, { recursive: true });
        fs.writeFileSync(path.join(ADDON_DIR, '$PBOPREFIX$'), PBO_PREFIX + '\n');
        const sources = new Map();
        for (const file of files) {
            fs.copyFileSync(path.join(ROOT, file.source), path.join(ADDON_DIR, file.name));
            sources.set(file.name, file.source);
        }
        const check = spawnSync(command, ['check', '--no-color'], { cwd: ROOT, encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 });
        if (check.error) {
            process.stderr.write('Cannot run hemtt check: ' + check.error.message + '\n');
            return 2;
        }
        const text = (check.stdout || '') + (check.stderr || '');
        const findings = parseOutput(text, sources);
        if (compilerFailure(findings, check.status)) {
            process.stderr.write('hemtt check exited with status ' + check.status + ' and printed no finding:\n');
            process.stderr.write(text.split(/\r?\n/).slice(0, 20).join('\n') + '\n');
            return 1;
        }
        const result = evaluate(findings, allowlist.entries);
        process.stdout.write(summarise({
            fileCount: files.length,
            version: missing.version,
            findings,
            result,
        }) + '\n');
        return result.unlisted.length > 0 ? 1 : 0;
    } finally {
        removeAddon();
        process.removeListener('SIGINT', onSignal);
        process.removeListener('SIGTERM', onSignal);
    }
}

function main(argv) {
    const args = argv.slice(2);
    let command = 'hemtt';
    for (let index = 0; index < args.length; index += 1) {
        if (args[index] === '--hemtt') {
            command = args[index + 1];
            index += 1;
            if (!command) {
                process.stderr.write('--hemtt needs a path to the executable.\n');
                return 2;
            }
        } else {
            process.stderr.write('Usage: node validation/check-runtime-sqf.cjs [--hemtt <path>]\n');
            return 2;
        }
    }
    return run(command);
}

if (require.main === module) {
    process.exitCode = main(process.argv);
}

module.exports = { parseOutput, evaluate, loadAllowlist, summarise, describe, normalisePath, compilerFailure };
