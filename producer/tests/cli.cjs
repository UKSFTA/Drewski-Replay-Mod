'use strict';
// CLI parity suite. Proves the .NET tool against the PowerShell baseline on the
// same fixture, checks the four exit codes and the locator cases, and fails
// when one byte of the recording changes.
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const crypto = require('node:crypto');
const zlib = require('node:zlib');
const {spawnSync} = require('node:child_process');
const {canonical, fixture} = require('./decode.cjs');
const {savePbo, member, openPbo, unpack} = require('../portable/lib/pbo-runtime.cjs');
const root = path.resolve(__dirname, '..', '..');

let failures = 0;
function check(condition, message) {
    if (!condition) { failures++; console.error('FAIL: '+message); }
}
// The tool prints native separators and Windows ends its lines with CRLF, so a
// printed path and a printed line are compared after both sides take one shape.
function flat(value) {
    return String(value === undefined || value === null ? '' : value).replace(/\\/g, '/');
}
function names(text, value) {
    return flat(text).includes(flat(value));
}
// Win32 resolves a short 8.3 path, but the tool prints the long form, so every
// expectation built from a short temp root failed a compare while every file
// operation still worked. The scratch root is taken in its long form once.
function tempRoot() {
    let full = os.tmpdir();
    try { full = fs.realpathSync.native(full); } catch (error) { full = path.resolve(full); }
    // libuv drops the extended prefix itself; a host that keeps it must not print one.
    return full.replace(/^\\\\\?\\/, '');
}
function firstLine(text) {
    return String(text === undefined || text === null ? '' : text).split(/\r?\n/)[0];
}
function sha256(text) {
    return crypto.createHash('sha256').update(text).digest('hex');
}
function sessions(directory) {
    const files = fs.readdirSync(directory).filter(name=>/_\d+\.aar\.gz$/.test(name)).sort();
    return files.map(name=>({
        name,
        hash: sha256(zlib.gunzipSync(fs.readFileSync(path.join(directory,name))).toString('utf8')
            .split('\n').filter(Boolean).map(canonical).join('\n')+'\n')
    }));
}
function combined(list) {
    return sha256(list.map(s=>s.name+'\t'+s.hash+'\n').join(''));
}
function binary(argument) {
    if (argument) return path.resolve(argument);
    if (process.env.DREWSKI_REPLAY) return path.resolve(process.env.DREWSKI_REPLAY);
    const built = [
        'producer/cli/bin/Release/net10.0/drewski-replay',
        'producer/cli/bin/Release/net10.0/drewski-replay.exe',
        'producer/cli/bin/linux-x64/drewski-replay',
        'producer/cli/bin/win-x64/drewski-replay.exe'
    ].map(p=>path.join(root,p)).filter(p=>fs.existsSync(p));
    // Newest first: a publish elsewhere used to sit behind an older convenience
    // build, so the suite tested a tool from hours before the source.
    built.sort((a,b)=>fs.statSync(b).mtimeMs-fs.statSync(a).mtimeMs);
    return built.length ? built[0] : null;
}
function shell() {
    return process.platform==='win32' ? 'powershell.exe' : 'pwsh';
}
function has(program) {
    return spawnSync(program,['--version'],{encoding:'utf8'}).status===0;
}
// Build the tool from this tree before discovery. A stale convenience build
// once reported two failures for source that was already correct.
function buildTool() {
    if (!has('dotnet')) {
        console.log('NOTE: dotnet is not installed, so the discovered binary is tested as found.');
        return;
    }
    const built = spawnSync('dotnet',['build',path.join(root,'producer','cli'),'-c','Release','--nologo'],{encoding:'utf8'});
    if (built.error) { check(false,'dotnet build did not start: '+built.error.message); return; }
    check(built.status===0, 'dotnet build exited '+built.status+': '+((built.stdout||'')+(built.stderr||'')).slice(-600));
}
function run(file,args) {
    return spawnSync(file,args,{encoding:'utf8'});
}
function engineHash(engine,extra) {
    const result = run(process.execPath,[path.join(__dirname,'decode.cjs'),'--engine',engine].concat(extra||[]));
    const match = /^combined ([0-9a-f]{64})$/m.exec(result.stdout||'');
    return {hash: match ? match[1] : null, status: result.status, output: (result.stdout||'')+(result.stderr||'')};
}
// A missing engine and a broken engine both print no hash, so test the host
// for the engine itself instead of reading its absence out of a null hash.
function engineInstalled(engine) {
    const program = engine==='powershell' ? 'powershell.exe' : 'pwsh';
    return !spawnSync(program,['-NoProfile','-Command','exit 0'],{encoding:'utf8'}).error;
}
// An engine that is not installed may SKIP only when the run did not ask for
// it. An engine that is installed and then fails must fail the suite.
function compareLeg(engine, result, requested, expected) {
    if (!engineInstalled(engine)) {
        if (requested) check(false, engine+' was requested but is not installed on this host');
        else console.log('SKIP: '+engine+' is not installed, so the '+engine+' leg is not compared.');
        return;
    }
    check(result.status===0, 'the '+engine+' decode exited '+result.status+': '+result.output.slice(-400));
    check(result.hash!==null, 'the '+engine+' decode printed no combined hash: '+result.output.slice(-400));
    if (result.hash!==null && expected!==null)
        check(result.hash===expected, 'the '+engine+' hash '+result.hash+' differs from '+expected);
    if (result.hash!==null && result.hash===expected)
        console.log('PASS: the CLI and '+engine+' decode the same fixture to '+expected);
}

function main(argv) {
    let chosen = null;
    const required = new Set();
    for (let i=0; i<argv.length; i++) {
        if (argv[i]==='--binary') chosen = argv[++i];
        else if (argv[i]==='--require') required.add(argv[++i]);
        else throw new Error('Unknown option '+argv[i]);
    }
    for (const engine of required) {
        if (!['pwsh','powershell'].includes(engine)) throw new Error('Unknown engine '+engine);
    }
    // Without --binary the suite tests the tool this tree builds. Rebuild first:
    // a convenience build from nine hours before the source once reported two
    // failures for code that was already fixed, and nothing named the binary.
    if (!chosen && !process.env.DREWSKI_REPLAY) buildTool();
    const tool = binary(chosen);
    if (!tool) {
        console.log('SKIP: no drewski-replay binary. Build producer/cli or pass --binary.');
        return 0;
    }
    console.log('Tool: '+tool+' ('+fs.statSync(tool).mtime.toISOString()+')');
    const cliExtra = ['--binary', tool];
    const scratch = fs.mkdtempSync(path.join(tempRoot(),'DrewskiCliTest-'));
    try {
        return suite(tool, cliExtra, scratch, required);
    } finally {
        if (path.dirname(scratch)!==tempRoot() || !/^DrewskiCliTest-[\w-]+$/.test(path.basename(scratch))) throw new Error('Unexpected scratch path');
        fs.rmSync(scratch,{recursive:true,force:true});
    }
}

function suite(tool, cliExtra, scratch, required) {
    const pwsh = engineHash('pwsh');
    const cli = engineHash('cli', cliExtra);
    check(cli.status===0, 'the CLI decode exited '+cli.status+' '+cli.output);
    check(cli.hash!==null, 'the CLI decode printed no combined hash');
    compareLeg('pwsh', pwsh, required.has('pwsh'), cli.hash);
    if (process.platform==='win32' || required.has('powershell')) {
        // Windows ships PowerShell 5.1, so on Windows its absence is a failure.
        compareLeg('powershell', engineHash('powershell'), true, cli.hash);
    } else {
        console.log('SKIP: Windows PowerShell 5.1 is not present on this host.');
    }

    // One changed byte in the recording must move the hash.
    const mutated = scratch+'/mutated.rpt';
    fs.mkdirSync(scratch+'/mutated',{recursive:true});
    const line = fixture(false).replace(',12000,',' ,12001,').replace('[12000,12000','[12001,12000');
    check(line!==fixture(false), 'the mutated fixture is identical to the original');
    fs.writeFileSync(mutated,line);
    const decoded = run(tool,['decode','--input',mutated,'--output',scratch+'/mutated']);
    check(decoded.status===0, 'the mutated fixture failed to decode: '+(decoded.stdout||'')+(decoded.stderr||''));
    const mutant = combined(sessions(scratch+'/mutated'));
    check(mutant!==cli.hash, 'a mutated recording produced the same hash as the baseline');
    console.log('PASS: a mutated recording hashes differently ('+mutant.slice(0,12)+').');

    // A binary that prints nothing must fail the parity harness.
    if (process.platform!=='win32') {
        const stub = scratch+'/stub.sh';
        fs.writeFileSync(stub,'#!/bin/sh\nexit 0\n',{mode:0o755});
        const stubbed = run(process.execPath,[path.join(__dirname,'decode.cjs'),'--engine','cli','--binary',stub]);
        check(stubbed.status!==0, 'a stub binary passed the parity harness');
        console.log('PASS: a stub binary fails the parity harness.');
    }

    const version = run(tool,['--version']);
    check(version.status===0, '--version exited '+version.status);
    check(/^drewski-replay \S+/.test(version.stdout||''), '--version printed no version: '+version.stdout);
    const bad = run(tool,['--badflag']);
    check(bad.status===2, '--badflag exited '+bad.status+', expected 2');
    const missing = run(tool,['decode','--input',scratch+'/absent.rpt','--output',scratch+'/absent']);
    check(missing.status===3, 'a missing input exited '+missing.status+', expected 3');
    check(names(missing.stderr, scratch+'/absent.rpt'), 'a missing input did not name the path: '+missing.stderr);
    fs.writeFileSync(scratch+'/truncated.rpt',fixture(true));
    const truncated = run(tool,['decode','--input',scratch+'/truncated.rpt','--output',scratch+'/truncated']);
    check(truncated.status===4, 'a truncated log exited '+truncated.status+', expected 4');
    check(/malformed row/.test(truncated.stderr||''), 'a truncated log did not report the malformed count: '+truncated.stderr);
    console.log('PASS: exit codes 0, 2, 3 and 4 behave as documented.');

    // Locator cases: the console runner behind the VSTest target.
    const locator = run('dotnet',['test',path.join(root,'producer','cli','tests'),'--nologo']);
    if (locator.error) {
        console.log('SKIP: dotnet is not available, so the locator cases did not run.');
    } else {
        const count = /cases (\d+)/.exec((locator.stdout||'')+(locator.stderr||''));
        check(locator.status===0, 'dotnet test exited '+locator.status+': '+((locator.stdout||'')+(locator.stderr||'')).slice(-400));
        check(count && Number(count[1])>=8, 'dotnet test ran fewer than 8 locator cases');
        console.log('PASS: '+(count?count[1]:'?')+' locator cases pass under dotnet test.');
    }

    // Conversion and receipt parity need a game install. install-replay needs
    // only a replay PBO, so a missing game must not hide that coverage.
    fs.writeFileSync(scratch+'/fixture.rpt',fixture(false));
    const converted = run(tool,['convert','--input',scratch+'/fixture.rpt','--out',scratch+'/cli','--session','2']);
    let replayPbo = null;
    if (converted.status===3) {
        console.log('SKIP: no Arma 3 install was found, so conversion and receipt parity did not run.');
    } else {
        check(converted.status===0, 'the CLI convert exited '+converted.status+': '+((converted.stdout||'')+(converted.stderr||'')).slice(-400));
        if (converted.status===0) {
            const replay = fs.readdirSync(scratch+'/cli').filter(name=>name.endsWith('.pbo'));
            check(replay.length===1, 'the CLI wrote '+replay.length+' replay PBOs');
            if (replay.length===1) {
                replayPbo = scratch+'/cli/'+replay[0];
                const receipt = replayPbo+'.json';
                check(fs.existsSync(receipt), 'the CLI wrote no receipt');
                if (fs.existsSync(receipt)) receiptParity(receipt, scratch);
                console.log('PASS: the CLI converted the fixture and wrote a receipt.');
            }
        }
    }
    installReplay(tool, replayPbo || syntheticReplay(scratch), scratch);
    installReplayDetected(tool, replayPbo || syntheticReplay(scratch), scratch);
    runtimeStamp(tool, scratch);
    surface(tool, scratch);
    selection(tool, scratch);
    truncation(tool, scratch);
    folderTruncation(tool, scratch);
    record(tool, scratch);
    recordPbo(tool, scratch);
    defaults(tool, scratch);
    return finish();
}

// The PowerShell driver discovers a game from the registry, which only exists
// on Windows, so a Linux baseline run needs ARMA3_PATH.
function receiptParity(receipt, scratch) {
    const game = process.env.ARMA3_PATH;
    if (has(shell()) && (process.platform==='win32' || game)) {
        const args = ['-NoProfile'];
        if (process.platform==='win32') args.push('-ExecutionPolicy','Bypass');
        args.push('-File',path.join(root,'producer','Convert-Replay.ps1'),
            '-InputPath',scratch+'/fixture.rpt','-OutputDirectory',scratch+'/ps','-Session','2');
        if (game) args.push('-GameDirectory',game);
        const baseline = run(shell(),args);
        if (baseline.status===3) {
            // A CI runner has no Arma 3 install, and the PowerShell driver finds
            // one only through the Windows registry.
            console.log('SKIP: the '+shell()+' baseline found no Arma 3 install, so receipt parity did not run.');
        } else if (baseline.status!==0) {
            check(false, 'the '+shell()+' baseline conversion exited '+baseline.status+': '+((baseline.stdout||'')+(baseline.stderr||'')).slice(-400));
        } else {
            const files = fs.readdirSync(scratch+'/ps').filter(name=>name.endsWith('.pbo.json'));
            check(files.length===1, 'the baseline wrote '+files.length+' receipts');
            if (files.length===1) {
                const left = JSON.parse(fs.readFileSync(receipt,'utf8'));
                const right = JSON.parse(fs.readFileSync(path.join(scratch,'ps',files[0]),'utf8'));
                check(JSON.stringify(left)===JSON.stringify(right), 'the CLI receipt differs from the '+shell()+' baseline');
                console.log('PASS: the CLI receipt matches the '+shell()+' baseline.');
            }
        }
    } else {
        console.log('SKIP: no PowerShell host, or no ARMA3_PATH on this host, so receipt parity did not run.');
    }
}

// install-replay needs the mission packer and Node, not an Arma 3 install.
function installReplay(tool, pbo, scratch) {
    const name = path.basename(pbo);
    const fresh = path.join(scratch,'install');
    const withNode = run(tool,['install-replay',pbo,fresh,'--node',whichNode()]);
    check(withNode.status===0, 'install-replay --node exited '+withNode.status+': '+((withNode.stdout||'')+(withNode.stderr||'')).slice(-400));
    const installed = path.join(fresh,name);
    check(fs.existsSync(installed), 'install-replay wrote no '+name);
    if (fs.existsSync(installed))
        check(fs.readFileSync(installed).equals(fs.readFileSync(pbo)), 'the installed replay differs from '+name);
    const badNode = run(tool,['install-replay',pbo,path.join(scratch,'install-bad'),'--node',path.join(scratch,'absent-node')]);
    check(badNode.status===3, 'a missing --node exited '+badNode.status+', expected 3');
    check(/Install Node\.js 22 or later/.test(badNode.stderr||''), 'a missing --node printed '+badNode.stderr);
    // A PBO without replay\actors.sqf is refused, so a wrong file cannot install.
    const incomplete = path.join(scratch,'CliIncomplete.Tanoa.pbo');
    savePbo(incomplete,[member('mission.sqm','"DRPortableDirect"')]);
    const refused = run(tool,['install-replay',incomplete,path.join(scratch,'install-incomplete'),'--node',whichNode()]);
    check(refused.status===4, 'a replay without actors.sqf exited '+refused.status+', expected 4');
    check(/Replay scripts are missing\./.test((refused.stdout||'')+(refused.stderr||'')),
        'a replay without actors.sqf printed '+((refused.stdout||'')+(refused.stderr||'')));
    check(!fs.existsSync(path.join(scratch,'install-incomplete','CliIncomplete.Tanoa.pbo')),
        'a replay without actors.sqf was installed anyway');
    console.log('PASS: install-replay copies '+name+', and a missing node or missing actors.sqf is reported.');
}

// A minimal finished replay PBO, so install coverage does not depend on the
// game install that conversion needs.
function syntheticReplay(scratch) {
    const pbo = path.join(scratch,'CliSuite.Tanoa.pbo');
    savePbo(pbo,[member('mission.sqm','"DRPortableDirect"'),member('replay\\actors.sqf','// replay actors')]);
    return pbo;
}

// A stamped replay and a legacy one: the current runtime installs quietly, and
// an older replay warns in one line but still installs with exit 0.
function runtimeStamp(tool, scratch) {
    const before = failures;
    const source = fs.readFileSync(path.join(root,'producer','runtime','replay','version.sqf'),'utf8');
    const match = /BRP_runtimeRevision\s*=\s*"([^"\s]*)"/.exec(source);
    check(match!==null, 'the runtime version file holds no revision constant');
    if (!match) return;
    const fields = [1,'"Tanoa"','"Test"',1000,15000,1,'[]','[]','[]',false,'"ASL"'];
    const stamp = (revision) => '['+fields.concat(revision ? ['"'+revision+'"'] : []).join(',')+']';
    const current = path.join(scratch,'CliStamped.Tanoa.pbo');
    savePbo(current,[member('mission.sqm','"DRPortableDirect"'),member('replay\\actors.sqf','// replay actors'),
        member('replay\\manifest.sqf',stamp(match[1]))]);
    const currentDir = path.join(scratch,'stamp-current');
    const quiet = run(tool,['replay',current,currentDir,'--node',whichNode()]);
    const quietText = (quiet.stdout||'')+(quiet.stderr||'');
    check(quiet.status===0, 'a current replay exited '+quiet.status+': '+quietText.slice(-400));
    check(!/Replay runtime|carries no runtime revision/.test(quietText), 'a current replay printed a warning: '+quietText.slice(-400));
    check(fs.existsSync(path.join(currentDir,path.basename(current))), 'a current replay was not installed');
    const legacy = path.join(scratch,'CliLegacy.Tanoa.pbo');
    savePbo(legacy,[member('mission.sqm','"DRPortableDirect"'),member('replay\\actors.sqf','// replay actors'),
        member('replay\\manifest.sqf',stamp(null))]);
    const legacyDir = path.join(scratch,'stamp-legacy');
    const warned = run(tool,['replay',legacy,legacyDir,'--node',whichNode()]);
    const warnedText = (warned.stdout||'')+(warned.stderr||'');
    const sentence = 'This replay carries no runtime revision. This toolkit ships '+match[1]+'. Reconvert the log to play the current runtime.';
    check(warned.status===0, 'a legacy replay exited '+warned.status+': '+warnedText.slice(-400));
    check(warnedText.includes(sentence), 'a legacy replay printed no warning: '+warnedText.slice(-400));
    check(warnedText.split('\n').filter(line=>line.indexOf('carries no runtime revision')>=0).length===1,
        'a legacy replay printed more than one warning: '+warnedText.slice(-400));
    check(fs.existsSync(path.join(legacyDir,path.basename(legacy))), 'a legacy replay was not installed');
    missingShipped(tool, legacy, scratch);
    if (failures===before) console.log('PASS: a current replay installs quietly and a legacy one warns once and still installs.');
}

// A toolkit that cannot read its own revision must say so once, then install.
// The copy carries the binary, the packer script and no runtime/replay/version.sqf.
function missingShipped(tool, pbo, scratch) {
    const home = path.join(scratch,'no-revision');
    const binaryDir = path.join(home,'producer','cli');
    const lib = path.join(home,'producer','portable','lib');
    fs.mkdirSync(lib,{recursive:true});
    fs.mkdirSync(path.join(home,'scripts'),{recursive:true});
    fs.cpSync(path.dirname(tool),binaryDir,{recursive:true});
    // Producer() only needs the marker file; Scripts() needs the packer beside it.
    fs.writeFileSync(path.join(home,'producer','export.cjs'),'// fixture\n');
    for (const name of ['pbo-runtime.cjs','replay-manifest.cjs','native-pack.cjs','animation-names.json'])
        fs.copyFileSync(path.join(root,'producer','portable','lib',name),path.join(lib,name));
    fs.copyFileSync(path.join(root,'scripts','mission-files.cjs'),path.join(home,'scripts','mission-files.cjs'));
    const binary = path.join(binaryDir,path.basename(tool));
    const out = path.join(scratch,'no-revision-install');
    const result = run(binary,['replay',pbo,out,'--node',whichNode()]);
    const text = (result.stdout||'')+(result.stderr||'');
    const line = 'Cannot read runtime/replay/version.sqf from this toolkit, so the runtime revision of this replay is not checked.';
    check(result.status===0, 'a toolkit with no shipped revision exited '+result.status+': '+text.slice(-400));
    check(text.includes(line), 'a toolkit with no shipped revision stayed silent: '+text.slice(-400));
    check(text.split('\n').filter(entry=>entry.includes('Cannot read runtime/replay/version.sqf')).length===1,
        'a toolkit with no shipped revision printed the fault more than once: '+text.slice(-400));
    check(!/Replay runtime |carries no runtime revision/.test(text), 'an unchecked replay still claimed a revision mismatch: '+text.slice(-400));
    check(fs.existsSync(path.join(out,path.basename(pbo))), 'a replay installed by a toolkit with no shipped revision was not written');
    console.log('PASS: a toolkit that cannot read its revision says so once and still installs.');
}

// One argument: --missions points at a temporary folder, so the detection path
// and its printed destination are covered without the real game folder.
function installReplayDetected(tool, pbo, scratch) {
    const missions = path.join(scratch,'missions','Arma 3','Missions');
    fs.mkdirSync(missions,{recursive:true});
    const detected = run(tool,['install-replay',pbo,'--missions',missions,'--node',whichNode()]);
    const text = (detected.stdout||'')+(detected.stderr||'');
    check(detected.status===0, 'a one-argument install-replay exited '+detected.status+': '+text.slice(-400));
    check(fs.existsSync(path.join(missions,path.basename(pbo))), 'a one-argument install-replay copied nothing');
    check(names(detected.stdout, missions), 'the destination was not printed: '+(detected.stdout||''));
    check(/@DrewskiReplayMod/.test(detected.stdout||''), 'the mod preset line was not printed');
    const absent = path.join(scratch,'absent-missions');
    const missing = run(tool,['install-replay',pbo,'--missions',absent,'--node',whichNode()]);
    check(missing.status===3, 'a missing --missions exited '+missing.status+', expected 3');
    check(names(missing.stderr, absent), 'the missing --missions path is not named: '+missing.stderr);
    console.log('PASS: install-replay detects the missions folder and reports a missing override.');
}

// The command surface: help verbs, the replay verb, the old name and the
// destination rules. Every case reads stdout and stderr only, so it needs no
// Arma 3 install.
function surface(tool, scratch) {
    for (const verb of ['help','--help']) {
        const helped = run(tool,[verb]);
        const text = (helped.stdout||'')+(helped.stderr||'');
        check(helped.status===0, verb+' exited '+helped.status+', expected 0');
        check(/Workflow:/.test(text) && /Advanced:/.test(text), verb+' printed no grouped usage: '+text.slice(0,200));
        for (const name of ['record','convert','replay','decode','prepare','--version'])
            check(text.includes(name), verb+' printed no '+name+' line');
    }
    console.log('PASS: help and --help print the grouped usage with exit 0.');
    const pbo = syntheticReplay(scratch);
    const legacy = run(tool,['install-replay',pbo,path.join(scratch,'replay-alias'),'--node',whichNode()]);
    const legacyText = (legacy.stdout||'')+(legacy.stderr||'');
    check(legacy.status===0, 'install-replay exited '+legacy.status+': '+legacyText.slice(-400));
    check(firstLine(legacy.stdout)==='install-replay is now replay.', 'install-replay printed no alias line: '+(legacy.stdout||'').slice(0,160));
    check(fs.existsSync(path.join(scratch,'replay-alias',path.basename(pbo))), 'install-replay copied nothing');
    const fresh = path.join(scratch,'replay-new','nested');
    check(!fs.existsSync(fresh), 'the replay destination already exists');
    const created = run(tool,['replay',pbo,fresh,'--node',whichNode()]);
    check(created.status===0, 'replay exited '+created.status+': '+((created.stdout||'')+(created.stderr||'')).slice(-400));
    check(fs.existsSync(path.join(fresh,path.basename(pbo))), 'replay did not create the destination folder');
    check(names(created.stdout, fresh), 'replay did not print the folder it used: '+(created.stdout||''));
    const both = run(tool,['replay',pbo,fresh,'--missions',path.join(scratch,'missions','Arma 3','Missions')]);
    const bothText = both.stderr||'';
    check(both.status===2, 'two destinations exited '+both.status+', expected 2');
    check(names(bothText, fresh) && bothText.includes('--missions'), 'the two destinations are not both named: '+bothText);
    check(/Quote a path that holds a space/.test(bothText), 'the quoting advice is missing: '+bothText);
    console.log('PASS: replay creates the destination, prints it and names both destinations.');
}

// The finished form of the shared fixture: the recorder closes a round with a
// BAR1 end row and the health row, and the RPT doubles the inner quotes.
function finishedFixture() {
    return fixture(false)
        + '19:59:10 "BAR1|[169,[""end"",16394,0]]"\n'
        + '19:59:10 "BELLUM_RECORDER_HEALTH|END|loss=[]"\n';
}

function selection(tool, scratch) {
    const logs = path.join(scratch,'logs');
    fs.mkdirSync(logs,{recursive:true});
    fs.writeFileSync(path.join(logs,'finished.rpt'),finishedFixture());
    fs.writeFileSync(path.join(logs,'unfinished.log'),fixture(false));
    const now = Date.now()/1000;
    fs.utimesSync(path.join(logs,'unfinished.log'),now,now);
    fs.utimesSync(path.join(logs,'finished.rpt'),now-600,now-600);
    // The folder case must skip the newer unfinished log and convert the older
    // finished one. Without a game install the tool stops at the locator.
    const chosen = run(tool,['convert',logs,'--out',path.join(scratch,'chosen'),'--session','1']);
    const chosenText = (chosen.stdout||'')+(chosen.stderr||'');
    if (chosen.status===3 && /Arma 3 game folder not found/.test(chosenText)) {
        console.log('SKIP: no Arma 3 install was found, so folder selection did not convert.');
    } else {
        check(chosen.status===0, 'convert from a folder exited '+chosen.status+': '+chosenText.slice(-400));
        if (chosen.status===0) {
            const written = fs.readdirSync(path.join(scratch,'chosen')).filter(name=>name.endsWith('.pbo'));
            check(written.length===1, 'folder selection wrote '+written.length+' replay PBOs');
            console.log('PASS: folder selection converted the finished log and skipped the newer unfinished one.');
        }
    }
    const staged = run(tool,['convert',path.join(logs,'unfinished.log'),'--out',path.join(scratch,'staged'),'--session','2']);
    const stagedText = (staged.stdout||'')+(staged.stderr||'');
    if (staged.status===3 && /Arma 3 game folder not found/.test(stagedText)) {
        console.log('SKIP: no Arma 3 install was found, so the .log staging path did not convert.');
    } else {
        check(staged.status===0, 'a .log input exited '+staged.status+': '+stagedText.slice(-400));
        check(/Staged .*unfinished\.log as .*recording\.rpt/.test(staged.stdout||''),
            'a .log input was not staged: '+stagedText.slice(-400));
        check(fs.readdirSync(logs).filter(name=>name.endsWith('.rpt')).length===1,
            'the staged .rpt copy was left beside the log');
        console.log('PASS: a .log input is staged as a .rpt and the staged name is printed.');
    }
    // No finished log: one line names the newest three candidates and what each
    // one is missing.
    const unfinished = path.join(scratch,'unfinished');
    fs.mkdirSync(unfinished,{recursive:true});
    ['a.log','b.rpt','c.txt','d.log'].forEach((name,index)=>{
        fs.writeFileSync(path.join(unfinished,name),'BAR1|[0,["session",2]]\n');
        const stamp = now-index*60;
        fs.utimesSync(path.join(unfinished,name),stamp,stamp);
    });
    const none = run(tool,['convert',unfinished,'--out',path.join(scratch,'none')]);
    check(none.status===3, 'an unfinished folder exited '+none.status+', expected 3');
    const line = (none.stderr||'').trim();
    check(line.indexOf('\n')<0, 'the selection failure is more than one line: '+line);
    check(/a\.log/.test(line) && /b\.rpt/.test(line) && /c\.txt/.test(line) && !/d\.log/.test(line),
        'the newest three candidates are not named: '+line);
    check(/end row/.test(line), 'the missing marker is not named: '+line);
    console.log('PASS: an unfinished folder fails with one line naming the newest three candidates.');
}

// record installs the payload, packs the mission and refuses a customized
// recorder file, all without PowerShell.
function record(tool, scratch) {
    const area = path.join(scratch,'record');
    const mission = path.join(area,'RecorderSmoke.VR');
    fs.mkdirSync(area,{recursive:true});
    fs.cpSync(path.join(root,'recorder','tests','RecorderSmoke.VR'),mission,{recursive:true});
    const result = run(tool,['record',mission,'--out',path.join(area,'out'),'--node',whichNode()]);
    const text = (result.stdout||'')+(result.stderr||'');
    check(result.status===0, 'record exited '+result.status+': '+text.slice(-400));
    const pbo = path.join(area,'out','RecorderSmoke.VR.pbo');
    check(fs.existsSync(pbo), 'record wrote no mission PBO');
    if (fs.existsSync(pbo)) {
        const members = openPbo(pbo).map(entry=>entry.name);
        check(members.includes('bellum\\init.sqf'), 'the packed mission has no recorder payload');
        check(members.includes('init.sqf'), 'the packed mission has no init.sqf');
    }
    // The recorder copies the newline the mission already uses, which is CRLF on
    // a Windows checkout, so both sides of this compare drop the carriage return.
    const init = fs.readFileSync(path.join(mission,'init.sqf'),'utf8').replace(/\r\n/g,'\n');
    check(init.startsWith('// Drewski Replay Mod\n[] execVM "bellum\\init.sqf";\n'),
        'record did not add the startup hook: '+JSON.stringify(init.slice(0,80)));
    const backups = path.join(area,'.drewski-replay-backups','RecorderSmoke.VR');
    check(fs.existsSync(backups) && fs.readdirSync(backups).length===1, 'record wrote no backup folder');
    const again = run(tool,['record',mission,'--out',path.join(area,'out'),'--node',whichNode()]);
    check(again.status===0, 'a second record exited '+again.status);
    check(/Recorder is already installed/.test(again.stdout||''),
        'a second record reinstalled the payload: '+(again.stdout||'').slice(-300));
    fs.appendFileSync(path.join(mission,'bellum','wire.sqf'),'// local edit\n');
    const refused = run(tool,['record',mission,'--out',path.join(area,'out'),'--node',whichNode()]);
    check(refused.status===4, 'a customized recorder file exited '+refused.status+', expected 4');
    check(/its own bellum\\wire\.sqf/.test(refused.stderr||''),
        'the customized file is not named: '+refused.stderr);
    console.log('PASS: record installs the payload, packs the mission, is idempotent and refuses a customized file.');
}


// record accepts a packed mission too: it unpacks the members, installs the
// payload, repacks under the original name and leaves mission.sqm untouched.
function recordPbo(tool, scratch) {
    const area = path.join(scratch,'record-pbo');
    const sqm = Buffer.from('version=12;\nclass Mission { class Entities {}; };\n');
    const input = path.join(area,'Packed.Altis.pbo');
    fs.mkdirSync(area,{recursive:true});
    savePbo(input,[member('mission.sqm',sqm)]);
    const out = path.join(area,'dist');
    const result = run(tool,['record',input,'--out',out,'--node',whichNode()]);
    const text = (result.stdout||'')+(result.stderr||'');
    check(result.status===0, 'record of a packed mission exited '+result.status+': '+text.slice(-400));
    const packed = path.join(out,'Packed.Altis.pbo');
    check(fs.existsSync(packed), 'record of a packed mission wrote no mission PBO');
    if (fs.existsSync(packed)) {
        const entries = openPbo(packed);
        const names = entries.map(entry=>entry.name);
        check(names.includes('bellum\\init.sqf'), 'the packed mission has no recorder payload');
        const init = entries.find(entry=>entry.name==='init.sqf');
        check(!!init, 'the packed mission has no init.sqf');
        if (init) check(unpack(init).toString('utf8').includes('execVM "bellum\\init.sqf";'),
            'the packed mission has no startup hook');
        const original = entries.find(entry=>entry.name==='mission.sqm');
        check(!!original && unpack(original).equals(sqm), 'the packed mission changed mission.sqm');
    }
    check(fs.existsSync(path.join(out,'.drewski-replay-backups','Packed.Altis')),
        'record of a packed mission wrote no backup tree beside the output');
    const lines = (result.stdout||'').split('\n');
    const server = lines.findIndex(line=>line.startsWith('Server mission file: '));
    const client = lines.findIndex(line=>line.startsWith('Client missions folder: '));
    check(server>=0, 'the server destination was not printed: '+text.slice(0,200));
    check(client>server, 'the client destination was not printed after the server destination: '+text.slice(0,300));

    const empty = path.join(area,'NoMission.Altis.pbo');
    savePbo(empty,[member('init.sqf','// no mission\n')]);
    const noMission = run(tool,['record',empty,'--out',path.join(area,'no-mission'),'--node',whichNode()]);
    check(noMission.status===4, 'a PBO without mission.sqm exited '+noMission.status+', expected 4');
    check(/no mission\.sqm member/.test(noMission.stderr||''),
        'a PBO without mission.sqm printed '+noMission.stderr);
    check(!fs.existsSync(path.join(area,'no-mission','NoMission.Altis.pbo')),
        'a PBO without mission.sqm was packed anyway');

    const other = path.join(area,'Other.Altis.pbo');
    savePbo(other,[member('mission.sqm',sqm),member('bellum\\init.sqf','// a different recorder\n')]);
    const clash = run(tool,['record',other,'--out',path.join(area,'clash'),'--node',whichNode()]);
    check(clash.status===4, 'a PBO with a different bellum payload exited '+clash.status+', expected 4');
    check(/different bellum payload/.test(clash.stderr||''),
        'a different bellum payload printed '+clash.stderr);

    const missions = path.join(area,'missions','Arma 3','Missions');
    fs.mkdirSync(missions,{recursive:true});
    const local = run(tool,['record',input,'--out',out,'--local','--missions',missions,'--node',whichNode()]);
    check(local.status===0, 'record --local exited '+local.status+': '+((local.stdout||'')+(local.stderr||'')).slice(-400));
    check(fs.existsSync(path.join(missions,'Packed.Altis.pbo')), 'record --local copied no mission');
    check((local.stdout||'').includes(missions), 'record --local did not print the client folder: '+(local.stdout||''));
    console.log('PASS: record reads a packed mission, refuses a missing or different payload, and copies with --local.');
}

// The four default output shapes. A run with no --out writes beside the input,
// so the caller names one path and gets the output next to it.
function defaults(tool, scratch) {
    const area = path.join(scratch,'defaults');
    const logs = path.join(area,'logs');
    fs.mkdirSync(logs,{recursive:true});
    fs.writeFileSync(path.join(logs,'finished.rpt'),finishedFixture());
    const beside = path.join(logs,'replays');
    const fileRun = run(tool,['convert',path.join(logs,'finished.rpt')]);
    const fileText = (fileRun.stdout||'')+(fileRun.stderr||'');
    check(fileRun.status===0 || /Arma 3 game folder not found/.test(fileText),
        'convert of a log exited '+fileRun.status+': '+fileText.slice(-300));
    check(fileText.includes('Output folder: '+beside), 'convert named no folder beside the log: '+fileText.slice(0,200));
    check(fs.existsSync(beside), 'convert wrote no replays folder beside the log');
    const folderRun = run(tool,['convert',logs]);
    const folderText = (folderRun.stdout||'')+(folderRun.stderr||'');
    check(folderText.includes('Output folder: '+beside), 'convert named no folder inside the input folder: '+folderText.slice(0,200));
    const mission = path.join(area,'Defaults.VR');
    fs.cpSync(path.join(root,'recorder','tests','RecorderSmoke.VR'),mission,{recursive:true});
    const folderRecord = run(tool,['record',mission,'--node',whichNode()]);
    check(folderRecord.status===0, 'record of a folder exited '+folderRecord.status+': '+((folderRecord.stdout||'')+(folderRecord.stderr||'')).slice(-300));
    check(fs.existsSync(path.join(area,'Defaults.VR.pbo')), 'record wrote no mission beside the folder');
    check(!fs.existsSync(path.join(area,'dist')), 'record created a dist folder');
    const pboRecord = run(tool,['record',path.join(area,'Defaults.VR.pbo'),'--node',whichNode()]);
    check(pboRecord.status===0, 'record of a packed mission exited '+pboRecord.status+': '+((pboRecord.stdout||'')+(pboRecord.stderr||'')).slice(-300));
    const recorded = path.join(area,'recorded','Defaults.VR.pbo');
    check(fs.existsSync(recorded), 'record wrote no packed mission into recorded');
    check(fs.existsSync(path.join(area,'Defaults.VR.pbo')), 'record overwrote the input mission');
    console.log('PASS: convert and record write beside the input when --out is absent.');
    collision(tool, area);
    fallback(tool, area);
}

// A packed mission already beside the Eden folder is a file the user may have
// downloaded. The run moves to recorded, then refuses when both targets are
// taken. A pre-existing identical output stays accepted.
function collision(tool, area) {
    const mission = path.join(area,'Collide.VR');
    fs.cpSync(path.join(root,'recorder','tests','RecorderSmoke.VR'),mission,{recursive:true});
    const beside = path.join(area,'Collide.VR.pbo');
    const spare = path.join(area,'recorded','Collide.VR.pbo');
    fs.writeFileSync(beside,'a downloaded mission\n');
    const moved = run(tool,['record',mission,'--node',whichNode()]);
    const movedText = (moved.stdout||'')+(moved.stderr||'');
    check(moved.status===0, 'the collision fallback exited '+moved.status+': '+movedText.slice(-400));
    check(movedText.includes('Default target exists: '+beside), 'the fallback named no existing file: '+movedText.slice(0,300));
    check(movedText.includes('Writing to '+spare), 'the fallback named no new path: '+movedText.slice(0,300));
    check(fs.readFileSync(beside,'utf8')==='a downloaded mission\n', 'the downloaded mission was overwritten');
    check(fs.existsSync(spare), 'the fallback wrote no packed mission into recorded');
    fs.writeFileSync(spare,'a different mission\n');
    const refused = run(tool,['record',mission,'--node',whichNode()]);
    const refusedText = (refused.stdout||'')+(refused.stderr||'');
    check(refused.status===4, 'two occupied targets exited '+refused.status+', expected 4');
    check(/Both default targets exist/.test(refusedText), 'two occupied targets printed '+refusedText.slice(0,300));
    check(/--out/.test(refusedText), 'the refusal does not suggest --out: '+refusedText.slice(0,300));
    check(fs.readFileSync(beside,'utf8')==='a downloaded mission\n', 'the downloaded mission was overwritten by the refusal');
    check(fs.readFileSync(spare,'utf8')==='a different mission\n', 'the recorded mission was overwritten by the refusal');
    const twin = path.join(area,'twin');
    const twinMission = path.join(area,'Twin.VR');
    fs.mkdirSync(twin,{recursive:true});
    fs.cpSync(path.join(root,'recorder','tests','RecorderSmoke.VR'),twinMission,{recursive:true});
    const first = run(tool,['record',twinMission,'--out',twin,'--node',whichNode()]);
    check(first.status===0, 'the first twin pack exited '+first.status);
    const second = run(tool,['record',twinMission,'--out',twin,'--node',whichNode()]);
    check(second.status===0, 'the identical twin pack exited '+second.status+': '+((second.stdout||'')+(second.stderr||'')).slice(-300));
    check(/Identical file already installed/.test(second.stdout||''), 'an identical mission was not recognised: '+(second.stdout||'').slice(-300));
    console.log('PASS: a taken default target moves to recorded, and two taken targets ask for --out.');
}

// An input folder the tool cannot write falls back to ./replays and says so in
// one line. A privileged account writes anywhere, so that host skips the case.
function fallback(tool, area) {
    const logs = path.join(area,'readonly');
    const cwd = path.join(area,'cwd');
    fs.mkdirSync(logs,{recursive:true});
    fs.mkdirSync(cwd,{recursive:true});
    fs.writeFileSync(path.join(logs,'finished.rpt'),finishedFixture());
    fs.chmodSync(logs,0o555);
    let writable = true;
    try { fs.writeFileSync(path.join(logs,'probe'),'x'); fs.unlinkSync(path.join(logs,'probe')); }
    catch (error) { writable = false; }
    if (writable) {
        fs.chmodSync(logs,0o755);
        console.log('SKIP: this account writes into a read-only folder, so the fallback did not run.');
        return;
    }
    const result = spawnSync(tool,['convert',path.join(logs,'finished.rpt')],{encoding:'utf8',cwd});
    fs.chmodSync(logs,0o755);
    const text = (result.stdout||'')+(result.stderr||'');
    check(text.includes('Cannot write to '+path.join(logs,'replays')), 'the fallback named no refused folder: '+text.slice(0,300));
    check(text.includes('Output folder: '+path.join(cwd,'replays')), 'the fallback used no folder in the caller folder: '+text.slice(0,300));
    check(fs.existsSync(path.join(cwd,'replays')), 'the fallback wrote no replays folder');
    console.log('PASS: an unwritable input folder falls back to ./replays and says so.');
}

// The same recorder rows, stopped without an end row: a heartbeat, then the
// half-written packet a killed process leaves behind.
function truncatedFixture() {
    let sequence = 0;
    const rows = fixture(false).trim().split('\n')
        .filter(line => line.indexOf('end')<0)
        .map(line => {
            const packet = JSON.parse(line.slice(5));
            packet[0] = sequence++;
            return 'BAR1|' + JSON.stringify(packet);
        });
    return rows.join('\n') + '\n'
        + '19:59:10 "BELLUM_RECORDER_HEALTH|2000|queue=0|staged=0|loss=[]"\n'
        + 'BAR1|[999,["batch",[["rm",2100';
}

// The wording and the receipt fields are checked without Arma 3; the end-to-end
// conversion needs the game data and says so when it is absent.
function truncation(tool, scratch) {
    const {qualityWarnings, truncationFields} = require('../export.cjs');
    const sentence = q => qualityWarnings(q, [], 500);
    const short = sentence({complete:false,truncated:true,endedAtMs:2000,reason:'no-end-marker'});
    check(short.length===1 && short[0]==='The log ends at 00:00:02 without an end marker. The replay covers up to that time.',
        'the truncated sentence reads '+JSON.stringify(short));
    const counted = qualityWarnings({complete:false,truncated:true,endedAtMs:3725000,reason:'no-end-marker'},
        ['Legacy fallback for 2 entities: position/yaw only'], 500);
    check(counted.length===2 && counted[0]==='The log ends at 01:02:05 without an end marker. The replay covers up to that time. The replay holds 500 entities.',
        'the truncated sentence with a fallback count reads '+JSON.stringify(counted));
    const plain = sentence({complete:false});
    check(plain.length===1 && plain[0]==='The log has no clean end marker. Take the log after the round ends. The replay holds 500 entities.',
        'the fallback sentence changed: '+JSON.stringify(plain));
    check(sentence({complete:true}).length===0, 'a complete log produced a warning');
    check(JSON.stringify(truncationFields({complete:true}))==='{}', 'a complete log gained receipt fields');
    check(JSON.stringify(truncationFields({truncated:true,endedAtMs:2000,reason:'no-end-marker'}))==='{"truncated":true,"endedAtMs":2000,"reason":"no-end-marker"}',
        'the truncated receipt fields are '+JSON.stringify(truncationFields({truncated:true,endedAtMs:2000,reason:'no-end-marker'})));
    console.log('PASS: the truncation sentence names the time and a complete log adds no receipt fields.');
    const input = path.join(scratch,'truncated.rpt');
    fs.writeFileSync(input,truncatedFixture());
    const out = path.join(scratch,'truncated');
    const result = run(tool,['convert',input,'--out',out,'--session','2','--node',whichNode()]);
    const text = (result.stdout||'')+(result.stderr||'');
    if (result.status===3 && /Arma 3 game folder not found/.test(text)) {
        console.log('SKIP: no Arma 3 install was found, so the truncated conversion did not run.');
        return;
    }
    check(result.status===0, 'the truncated conversion exited '+result.status+': '+text.slice(-400));
    if (result.status!==0) return;
    check(text.includes('The log ends at 00:00:02 without an end marker. The replay covers up to that time.'),
        'the truncated conversion printed no end time: '+text.slice(-400));
    const receipts = fs.readdirSync(out).filter(name=>name.endsWith('.pbo.json'));
    check(receipts.length===1, 'the truncated conversion wrote '+receipts.length+' receipts');
    if (receipts.length!==1) return;
    const receipt = JSON.parse(fs.readFileSync(path.join(out,receipts[0]),'utf8'));
    check(receipt.truncated===true, 'the receipt has no truncated flag: '+JSON.stringify(Object.keys(receipt)));
    check(receipt.endedAtMs===2000, 'the receipt endedAtMs is '+receipt.endedAtMs);
    check(receipt.reason==='no-end-marker', 'the receipt reason is '+receipt.reason);
    check(receipt.sourceQuality && receipt.sourceQuality.truncated===true, 'the quality summary has no truncated flag');
    console.log('PASS: a truncated log converts and its receipt names the end time and the reason.');
}

// Folder selection must accept the log a server stop cut off, and say what each
// candidate lacks when it cannot.
function folderTruncation(tool, scratch) {
    const cut = path.join(scratch,'folder-cut');
    fs.mkdirSync(cut,{recursive:true});
    fs.writeFileSync(path.join(cut,'cut.rpt'),truncatedFixture());
    const single = run(tool,['convert',cut,'--out',path.join(scratch,'folder-cut-out'),'--session','2','--node',whichNode()]);
    const singleText = (single.stdout||'')+(single.stderr||'');
    if (single.status===3 && /Arma 3 game folder not found/.test(singleText)) {
        console.log('SKIP: no Arma 3 install was found, so the truncated folder conversion did not run.');
    } else {
        check(single.status===0, 'a folder holding only a truncated log exited '+single.status+': '+singleText.slice(-400));
        if (single.status===0) {
            check(singleText.includes('The log ends at 00:00:02 without an end marker.'),
                'the truncated folder conversion named no end time: '+singleText.slice(-300));
            const receipts = fs.readdirSync(path.join(scratch,'folder-cut-out')).filter(name=>name.endsWith('.pbo.json'));
            check(receipts.length===1, 'the truncated folder conversion wrote '+receipts.length+' receipts');
            if (receipts.length===1) {
                const receipt = JSON.parse(fs.readFileSync(path.join(scratch,'folder-cut-out',receipts[0]),'utf8'));
                check(receipt.truncated===true, 'the folder receipt has no truncated flag');
                check(receipt.endedAtMs===2000, 'the folder receipt endedAtMs is '+receipt.endedAtMs);
            }
        }
    }
    // A finished log wins over a newer log that a stop cut off.
    const both = path.join(scratch,'folder-both');
    fs.mkdirSync(both,{recursive:true});
    fs.writeFileSync(path.join(both,'finished.rpt'),finishedFixture());
    fs.writeFileSync(path.join(both,'cut.rpt'),truncatedFixture());
    const now = Date.now()/1000;
    fs.utimesSync(path.join(both,'finished.rpt'),now-600,now-600);
    fs.utimesSync(path.join(both,'cut.rpt'),now,now);
    const picked = run(tool,['convert',both,'--out',path.join(scratch,'folder-both-out'),'--session','2','--node',whichNode()]);
    const pickedText = (picked.stdout||'')+(picked.stderr||'');
    if (picked.status===3 && /Arma 3 game folder not found/.test(pickedText)) {
        console.log('SKIP: no Arma 3 install was found, so folder preference did not run.');
    } else {
        check(picked.status===0, 'the mixed folder exited '+picked.status+': '+pickedText.slice(-400));
        if (picked.status===0) {
            const receipts = fs.readdirSync(path.join(scratch,'folder-both-out')).filter(name=>name.endsWith('.pbo.json'));
            check(receipts.length===1, 'the mixed folder wrote '+receipts.length+' receipts');
            if (receipts.length===1) {
                const receipt = JSON.parse(fs.readFileSync(path.join(scratch,'folder-both-out',receipts[0]),'utf8'));
                check(receipt.truncated===undefined, 'the newer truncated log won over the finished log');
                check(receipt.sourceQuality && receipt.sourceQuality.complete===true, 'the finished log was not the one converted');
            }
            check(!pickedText.includes('The log ends at'), 'the mixed folder named a truncation: '+pickedText.slice(-300));
        }
    }
    // Neither kind: exit 3, one line, each candidate named with what it lacks.
    const none = path.join(scratch,'folder-none');
    fs.mkdirSync(none,{recursive:true});
    const cutRows = truncatedFixture().split('\n').filter(line=>line.indexOf('BELLUM_RECORDER_HEALTH')<0).join('\n');
    fs.writeFileSync(path.join(none,'stale.rpt'),'19:59:10 "BELLUM_RECORDER_HEALTH|100000|queue=0|staged=0|loss=[]"\n'+cutRows);
    fs.writeFileSync(path.join(none,'bare.rpt'),cutRows);
    const refused = run(tool,['convert',none,'--out',path.join(scratch,'folder-none-out')]);
    const refusedText = (refused.stderr||'').trim();
    check(refused.status===3, 'a folder with no usable log exited '+refused.status+', expected 3');
    check(refusedText.indexOf('\n')<0, 'the selection failure is more than one line: '+refusedText);
    check(/bare\.rpt has no end row and no closing health marker/.test(refusedText), 'a log without a heartbeat was described wrongly: '+refusedText);
    check(/stale\.rpt has no end row and no closing health marker, and its last heartbeat at 00:01:40 has no data in the 15 seconds before it/.test(refusedText),
        'a present heartbeat was reported as missing: '+refusedText);
    console.log('PASS: folder selection accepts a truncated log, prefers a finished one and names what is missing.');
}

function whichNode() {
    return process.execPath;
}function finish() {
    if (failures>0) {
        console.error('FAILED: '+failures+' CLI parity check(s)');
        return 1;
    }
    console.log('PASS: CLI parity suite complete.');
    return 0;
}

try {
    process.exitCode = main(process.argv.slice(2));
} catch (error) {
    console.error('FAIL: '+error.message);
    process.exitCode = 1;
}
