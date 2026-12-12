# Validation

Run commands from the source root. Use a disposable mission and destination folder for installation and conversion checks.

| Check | Command or fixture | Pass condition |
| --- | --- | --- |
| Desktop build | `.\Build.ps1` | Produces the Windows executable |
| Recorder installation | `.\recorder\tests\Test-Install.ps1` | Preflight, repeat installation, local edits, backup handling and remote execution checks pass |
| Recording and conversion | `node producer/tests/smoke.cjs` on a PC with Arma 3 and Node | Selects the requested round, preserves samples and gestures, verifies the PBO, and handles invalid or duplicate destinations |
| Decode parity | `node producer/tests/decode.cjs --engine pwsh`, `--engine powershell`, or `--engine cli --binary <tool>` | One combined SHA-256 for every engine |
| JSON contract | `node producer/tests/json.cjs` | 20 typed cases and 8 malformed or depth cases pass |
| CLI parity | `node producer/tests/cli.cjs` | Equal hashes, exit codes 0, 2, 3 and 4, and the locator cases pass |
| Game data folder | `node producer/tests/game-data.cjs` | Upper-case and lower-case `addons` folders resolve |
| Packer parity | `node scripts/tests/mission-files.cjs` | The recorded PBO SHA-256 and member order match on both hosts |
| Recorder installer on Linux | `pwsh -File recorder/tests/Test-Install-Linux.ps1` | Preview list, payload bytes, case-fold refusal and path checks pass |
| Linux round trip | `pwsh -File validation/Test-LinuxRoundTrip.ps1 -ServerDirectory "<server>" -GameDirectory "<client>"` | Records one round on a headless server, converts the log and validates the replay PBO; `-TimeoutSeconds` and `-KeepArtifacts` control time and cleanup |
| Packaged application | `powershell.exe -STA -File validation/Desktop-Smoke.ps1 -ToolkitDirectory "<extracted app folder>" -Recording "<test RPT>"` | App buttons install, export and convert a mission, then install the replay and verify the server mod and key |
| Retail capture | `recorder/tests/RecorderSmoke.VR`; then `node recorder/tests/check-capture.cjs "<RPT>" "<decoded.aar.gz>"` | Compare expected actor state, equipment, vehicle state and writer output against the decoded log |
| Retail playback | `viewer/tests/prepare-observed-replay.cjs` and `viewer/tests/observe.sqf` | Stage a converted VR fixture in a new test mission. Inspect its RPT for completed playback checks and failures |
| In-game menus | `validation/replay-ui-probe.sqf` | Append to the client init of an isolated VR replay fixture with the actor and seat timings specified in the probe. Look for `DR_UI_DONE`, pass records and zero failure records |
| Replay probe | `node validation/probe-replay.cjs "<replay.pbo>" [--mod <folder>] [--allow-fallback] [--keep] [--capture] [--timeout <s>] [--set NAME=VALUE]...`, then `node validation/tests/probe-replay.cjs` | One client launch plays the replay to its own `DRPROBE|end`, and the verdict weighs the ready and end marks, the marks at 1 s and 5 s, the frame gap against a stated 250 ms ceiling, the absence of a `DREWSKI_FALLBACK` line, and a clock that advanced at least 95 percent of the wall time. The copy differs from the input in two members: `init.sqf` gains `BRP_probe = true`, one `NAME = VALUE;` line per repeatable `--set`, and the probe call, and `replay\probe.sqf` is added. Each stated setting is printed in the header, so a run that turns a runtime gate off states which one. `--set` refuses a name that is not an identifier, a pair with no value, and the probe's own gate. Exits 0 on pass, 2 for an input it cannot read, 3 for a prerequisite it names (client, Proton, prefix, Steam, a client already running, the mod archive) and 4 on a failed probe. The bound comes from the copy's `replay\manifest.sqf` (the replay plus 240 s to reach the first frame and 120 s of slack), and a stated `--timeout` below it is refused with exit 2 before any client starts. Any `DREWSKI_FALLBACK` line fails by default; `--allow-fallback` reports the count and up to three missing classes instead. The parser and verdict cases pass with no game |
| Viewer log analysis | `node validation/analyse-viewer-log.cjs "<RPT>"`; then `node validation/tests/analyse-viewer-log.cjs` | Prints the sample counts, the peak and 95th percentile of the frame gap and each phase, the lowest fps, the range and the `DREWSKI_` line counts; exits 0 on a readable log, 2 on an unreadable file and 3 without timing lines; the test cases pass |
| Runtime SQF compile and lint | `node validation/check-runtime-sqf.cjs`; then `node validation/tests/check-runtime-sqf.cjs` | Copies the runtime `.sqf` files into a temporary addon, runs `hemtt check`, removes the addon and leaves `git status` clean; exits 0 when every error is in `validation/runtime-sqf-allowlist.json`, 1 on an unlisted error, 2 on a setup fault and 3 without `hemtt` on the PATH; it reads syntax only and does not check types; the test cases pass |

Run the retail recording checks once with vanilla Arma and again with the supported server preset. Include a connected client when exercising ownership or network delivery. A local conversion test measures the producer; it cannot measure server frame time or multiplayer transfer.

Before distributing, inspect both ZIP inventories. Keep recordings, generated missions, local profiles, previous test results, repository metadata and private signing keys outside the download. Retain the component licenses and the viewer's public signature key.

## Vehicle and recording regressions

Run `node producer/tests/smoke.cjs` to check all channel names and phases at widths 32, 96, 97, 104, 107 and 256. The script runs on Windows PowerShell or PowerShell 7 (`pwsh`). It uses whichever host is installed and prints the name it used. It skips only when neither host exists.

For multiplayer delivery, install the recorder into a disposable copy of `recorder/tests/VehicleDelivery.VR`. Start a private VR dedicated server with two local headless clients. Run with vanilla content and again with CBA and ACE. Keep logging enabled on all three machines. Wait for LAB_DONE in the server log and shut down the test instances before reading the logs.

```powershell
.\recorder\tests\Decode-Delivery.ps1 server.rpt decoded
node recorder/tests/check-destruction.cjs (Get-Item decoded/*.aar.gz).FullName server.rpt hc1.rpt hc2.rpt
```

The test checks four vehicles per owner, three owners, the exact destruction data sent and received, the independent server event, and the delivery counters. Audit logging belongs only in this test mission.

For private historical recordings, keep the original server log and trusted PBO JSON receipts outside the repository. Use one baseline folder per log. Supply a new destination for each test. The optional minimum width applies to every round. For an intentional format change, review differences before replacing any baseline.

```powershell
.\validation\Test-Recording.ps1 -InputLog server.rpt -Baseline previous -Destination fresh -MinimumChannels 107
```
