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
| Tracking label text | `node producer/tests/hud-label.cjs` | The label renders the same text for every state and is joined once |
| Mission addOns shapes | `node producer/tests/portable-mission.cjs` | The shipped template names only addons that exist, and a recorded or classic archive rewrites to the same addon list |
| Packer parity | `node scripts/tests/mission-files.cjs` | The recorded PBO SHA-256 and member order match on both hosts |
| Recorder installer on Linux | `pwsh -File recorder/tests/Test-Install-Linux.ps1` | Preview list, payload bytes, case-fold refusal and path checks pass |
| Linux round trip | `pwsh -File validation/Test-LinuxRoundTrip.ps1 -ServerDirectory "<server>" -GameDirectory "<client>"` | Records one round on a headless server, converts the log and validates the replay PBO; `-TimeoutSeconds` and `-KeepArtifacts` control time and cleanup |
| Packaged application | `powershell.exe -STA -File validation/Desktop-Smoke.ps1 -ToolkitDirectory "<extracted app folder>" -Recording "<test RPT>"` | App buttons install, export and convert a mission, then install the replay and verify the server mod and key |
| Retail capture | `recorder/tests/RecorderSmoke.VR`; then `node recorder/tests/check-capture.cjs "<RPT>" "<decoded.aar.gz>"` | Compare expected actor state, equipment, vehicle state and writer output against the decoded log |
| Retail playback | `viewer/tests/prepare-observed-replay.cjs` and `viewer/tests/observe.sqf` | Stage a converted VR fixture in a new test mission. Inspect its RPT for completed playback checks and failures |
| In-game menus | `validation/replay-ui-probe.sqf` | Append to the client init of an isolated VR replay fixture with the actor and seat timings specified in the probe. Look for `DR_UI_DONE`, pass records and zero failure records |
| Replay probe | `node validation/probe-replay.cjs <replay.pbo> --mod <viewer mod folder> [--allow-fallback] [--runtime <auto|archive|checkout>] [--set NAME=VALUE] [--seek <ms>] [--fidelity] [--keep] [--timeout <s>]`; then `node validation/tests/probe-replay.cjs` | One client launch plays the replay to its own end. The verdict reads the report that the replay wrote. The probe weighs ten things, and `--fidelity` adds the diff rows. They are the ready mark, the seek, the warm-up pass, the marks, the end mark and the safety stop. It also weighs the frame gap, a fallback line, the clock and the log integrity. The marks land at 1 s and every 5 s after it. The frame gap must stay under a 250 ms ceiling after the first second. A fallback line fails the run unless `--allow-fallback` states otherwise. The clock must reach 95 percent of the wall time. A cut or unreadable marker fails the log integrity row. It exits 0 on pass and 4 on a failed probe. It exits 2 for an input it cannot read. It exits 3 for a missing prerequisite or a client that already runs. `--seek` starts the window under test at a stated timecode: the replay is still loaded from its first frame, then seeked once, and every row after the seek is weighed from that timecode. The seek row states the timecode and the generation the window was opened on, and a seek a later request superseded fails the row. It derives the bound from the window under test, using the duration in `replay\manifest.sqf`. The bound is the window, 240 s to reach the first frame and 120 s of slack. It refuses a `--timeout` below that bound with exit 2. The copy differs from the input in two members. It sets `BRP_probe = true` in `init.sqf`, adds one `NAME = VALUE;` line for each `--set`, and compiles the probe. It also adds `replay\probe.sqf`. `--set` states one mission variable in the copy. Use it to bisect a suspected gate. It refuses a name that is not an identifier, a value it cannot use and the probe's own gate. The `--allow-fallback` flag reports the count and up to three missing classes. The `--runtime` flag decides whether the copy takes the checkout's `warmup.sqf` and `powertrain.sqf`: `auto` ships them only when the archive's manifest revision differs from the checkout's `version.sqf`, `archive` weighs the replay as built, and `checkout` always ships. The `runtime` row states which ran. The `--keep` flag keeps the mission copy and the profile folder. The test cases pass with no game |
| Fidelity diff | `node validation/probe-replay.cjs <replay.pbo> --mod <viewer mod folder> --fidelity`; or `node validation/fidelity-diff.cjs <replay.pbo> <report.rpt>`; then `node validation/tests/fidelity-diff.cjs` | Weighs what playback produced against what the recording holds. `--fidelity` sets `BRP_fidelity = true` in the copy, ships `replay\bootstrap.sqf` and `replay\fidelity.sqf` from this checkout, and adds the diff rows to the verdict. The runtime then logs one `FID\|` line per sampled actor: replay time, actor id, world position in centimetres, stance, animation, life state, eye direction in degrees, and the recorded stance, animation and life state. A chunk edge samples every actor, and a one-second rotation samples five, so a 50-actor replay costs at most 5 lines a second. The diff reads the recording's own chunk pages, not the converter's output, and reports per actor and overall: sample count, position error mean, p95 and max in metres, eye error in degrees, stance, animation and life-state match, actors recorded but never seen, actors seen but never recorded, and the replay-time coverage. It states the 60 degree head-turn cap when an eye error reaches it. The gate is off in every other run, so a normal replay compiles no sampler and logs no line. The test cases pass with no game |
| Viewer log analysis | `node validation/analyse-viewer-log.cjs "<RPT>"`; then `node validation/tests/analyse-viewer-log.cjs` | Prints the sample counts, the peak and 95th percentile of the frame gap and each phase, the lowest fps, the range and the `DREWSKI_` line counts; exits 0 on a readable log, 2 on an unreadable file and 3 without timing lines; the test cases pass |
| Runtime SQF compile and lint | `node validation/check-runtime-sqf.cjs`; then `node validation/tests/check-runtime-sqf.cjs` | Copies the runtime `.sqf` files into a temporary addon. It runs `hemtt check` and removes the addon. It fails on an error that the allowlist does not list. Each allowlist entry carries a reason. It exits 0 when every error is listed. It exits 1 on an unlisted error, 2 on a setup fault and 3 without `hemtt`. It catches a syntax and linter fault only, and no type or gameplay fault. The test cases pass |

Run the retail recording checks once with vanilla Arma and again with the supported server preset. Include a connected client when exercising ownership or network delivery. A local conversion test measures the producer. It cannot measure server frame time or multiplayer transfer.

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
