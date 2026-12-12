# Maintenance map

## From mission to replay

```text
Desktop app  app/ReplayTools.cs
  Mission recorder
    recorder/Install-Recorder.ps1    check and install capture scripts
    scripts/mission-files.cjs       package the editable mission for hosting
  Replay converter
    producer/Convert-Replay.ps1     select input, rounds and output
      producer/rpt/                 decode RPT records and build checkpoints
      producer/export.cjs           assemble one mission per round
        producer/bake/              build animation corrections
        producer/runtime/           supply the replay mission and its menus
        producer/portable/          encode, verify and write the PBO
  Viewer setup
    scripts/mission-files.cjs       install a finished replay
    scripts/Install-Viewer.ps1      verify and install the shared server addon
```

## Where to make a change

| Change | Start here | Check afterwards |
| --- | --- | --- |
| Desktop menus or help | `app/ReplayTools.cs` and `app/Theme.xaml` | Desktop workflow, including from an extracted ZIP |
| Mission installation or remote execution | `recorder/Install-Recorder.ps1` and `recorder/MissionConfig.ps1` | Installer, reinstall and backup tests |
| Recorded entity fields | `recorder/payload/bellum/replay-capture.sqf`, `local.sqf` and `vehicle-capture.sqf` | Capture on the owning machine and decode the resulting RPT |
| Server acceptance and output | `BAR_fnc_receive` and `BAR_fnc_emit` in `recorder/payload/bellum/init.sqf`, plus `delivery.sqf` and `wire.sqf` | Converter round trip, packet gaps and round boundaries |
| Conversion or file size | `producer/export.cjs`, `producer/rpt/ReplayConverter.cs` and `producer/portable/lib/direct.cjs` | Decoded pages, schedules, receipt and size check |
| Playback and scrubbing | `producer/runtime/replay/bootstrap.sqf`, `player.sqf` and `seek-state.sqf` | Forward and backward seeks, repeated requests and actor restoration |
| In-game menus | `navigation.sqf` for the roster and guide, `hud.sqf` for the timeline, `lighting.sqf` and `portrait-ui.sqf` for lighting | In-game replay UI probe |
| Camera input | `producer/runtime/replay/camera.sqf` and `manual-camera.sqf` | Follow, mounts, deliberate release and key guide |
| Shared addon | `addons/`, `viewer/generate-hemtt.cjs` and `.hemtt/project.toml` | Rebuild, compare addon contents and verify server installation |

The in-game menus are embedded in each exported mission. Convert a new replay to exercise a template change. Existing PBOs keep their embedded scripts. Legacy 3.6.5 conversions have a separate compatibility path in `direct.cjs`.

## Build on Windows

1. Run `.\Build.ps1` in Windows PowerShell to compile the WPF executable with the .NET Framework compiler.
2. Use `.\scripts\Prepare-Runtime.ps1 -NodeArchive <upstream-zip>` to stage the pinned Windows x64 Node runtime. Supply `-LegacyArchiveReader <reader-exe>` to include the supported BRL reader. The script validates the input digests.
3. Generate the viewer addon sources with `node viewer/generate-hemtt.cjs "<Arma 3 folder>"`. The generator writes `addons/dr_portable` and `addons/dr364seats` from the installed game. Git ignores both folders and the generator rebuilds them on demand. The generator stays outside the HEMTT hooks because HEMTT hooks cannot run Node.
4. Run `hemtt check -p -e`, then `hemtt build --no-bin`. The addons contain config, stringtables and RTM files only, so they do not need binarization. The build output is `.hemttout/build`.
5. To compare the HEMTT output with the previous payload, add `--legacy-pbo "<new output folder>"` to step 3. Then run `node viewer/tests/compare-viewer.cjs "<new output folder>" .hemttout/build`. The comparison checks the addon set, the PBO prefixes, the member names, the class sets and the stringtable keys.
6. For a signed distribution, stage matching signed PBOs and their public key under `viewer/@DrewskiReplayMod`. The server installer checks `scripts/viewer-hashes.json` against that directory. Keep private keys outside the checkout. A local build produces no signature. Signing is a separate step.
7. Run the [validation checks](../validation/README.md). Create a Windows ZIP with `.\scripts\Package-Windows.ps1 -DestinationZip <new-zip-outside-checkout> -ViewerRelease <release-zip>`. The release ZIP comes from `.\scripts\Release-Viewer.ps1`. The packager stages the release at `viewer\@DrewskiReplayMod` and checks every staged file against `scripts/viewer-hashes.json`. It then verifies every archived file against its staged source.

HEMTT adds the project prefix to each PBO file name. The build produces `dr_br103_goggles.pbo`, `dr_dr364seats.pbo` and `dr_dr_portable.pbo`. The PBO prefix inside each file: `dr\addons\br103_goggles`, `dr364seats` and `dr_portable`. The first moved from the flat legacy prefix so the addon needs no `ignore_pboprefix` exception; it holds a single config and nothing references its files. The other two keep their flat prefixes, because replays reference `\dr364seats\p<n>.rtm`.

`scripts/viewer-hashes.json` and `scripts/Install-Viewer.ps1` use the HEMTT file names. An upgrade moves the previous `<addon>.pbo` files and the old key into `@DrewskiReplayMod/.drewski-replay-backup-<timestamp>` before it installs. The game then loads one copy of each class.

The release script packs the ZIP itself, because HEMTT stamps `meta.cpp` with the build time and gives every archive entry the build time. `scripts/Release-Archive.ps1` writes one timestamp from the pinned version, or from `SOURCE_DATE_EPOCH` when it is set, and one entry order and entry time. The script then builds the same source twice and fails the release if the PBO hashes or the ZIP hash differ. The PBOs and `mod.cpp` are also pinned in `scripts/viewer-hashes.json`.

The Windows ZIP places the executable and start guide at its root. **viewer** contains the launcher mod, **docs** contains user instructions and notices, and **Support** holds the producer, recorder, scripts and Node runtime. The source tree keeps these components at the root for editing.
