# Record, convert and watch

## Record a mission

1. Extract the Windows ZIP. Open **Drewski Replay Tools.exe** and select **Mission recorder**.
2. Choose the editable mission's `mission.sqm`. In Eden, **Scenario → Open Scenario Folder** shows its location. A packed mission needs the command line `record`. See [Command line](#command-line).
3. Choose **Check mission** to preview the installation. For an Eden test, choose **Install recorder**. For a dedicated server, choose a destination and **Install and export PBO**. Upload that mission to the server's multiplayer missions folder and select it when you host.
4. Run the mission with the usual mod preset and RPT logging enabled. Keep the host's RPT when the round ends.

The recorder saves every file it changes in a sibling `.drewski-replay-backups` folder. A conflict in an existing recorder or remote-execution configuration appears in the job log. Keep the original mission and its backup while you resolve a conflict.

The recorder needs Arma 3 2.10 or later. It captures a thrown or script-created projectile from the engine event `ProjectileCreated`, which arrived in 2.10. An older game build records no projectile that no weapon fired. The recorder does not depend on ACE or CBA, and it needs no other mod beside the mission's own content.

## Convert the recording

In **Replay converter**, select the host's log. Windows clients and listen servers write RPTs to `%LOCALAPPDATA%\Arma 3`. For a dedicated server, look in the folder named by its `-profiles` launch parameter, or in the local application data of the server account.

Choose **Singleplayer**, **Multiplayer**, or **Custom folder**, then **Convert and export**. The default exports every recorded round. Use **Round and legacy options** to choose one round. Conversion needs a local Arma 3 installation and temporary space. The Windows toolkit contains its conversion runtime.

| Input | How to use it |
| --- | --- |
| `.rpt` or `.rpt.gz` | Select a log from a mission with the recorder installed. |
| `.aar.gz` | Select a decoded log. Use all rounds to read the archive regardless of its original round number. |
| `.brl` | Select a completed background log. This format needs the bundled legacy reader. |
| Original 3.6.5 producer PBO | Supply its matching animation bank in the legacy options. |
| Finished replay PBO | Open **Viewer setup** to play it directly. |

Keep the source log. The conversion report names missing packets and incomplete rounds. If an output file exists, use a new folder. The exporter refuses to replace an existing replay or its receipt.

## Command line

The .NET converter `drewski-replay` runs the same conversion as the app. It runs on Windows and Linux. `producer\Convert-Replay.ps1` passes its parameters to the converter.

| Task | Command | Equivalent |
| --- | --- | --- |
| Decode a log | `drewski-replay decode --input <log> --output <folder> [--session <n>] [--recover]` | None. The app converts in one step. |
| Convert a log | `drewski-replay convert <log or folder> [--out <folder>] [--game <path>] [--node <path>] [--session <n>] [--recover] [--bank <folder>]` | `producer\Convert-Replay.ps1 -InputPath <log> -OutputDirectory <folder>`, or **Replay converter** in the app |
| Add the recorder and pack | `drewski-replay record <mission folder or mission.pbo> [--out <folder>] [--missions <folder>] [--local] [--node <path>]` | **Install and export PBO** in **Mission recorder** |
| Pack a mission | `drewski-replay prepare <mission folder> <destination> [--node <path>]` | `node scripts\mission-files.cjs prepare <mission> <destination>` |
| Play a replay | `drewski-replay replay <replay pbo> [destination] [--missions <folder>] [--node <path>]` | **Install replay** in **Viewer setup**, or `node scripts\mission-files.cjs install <pbo> <destination>` |

Run `drewski-replay --help` to print the verbs and their options. Run `drewski-replay --version` to print the tool version.

### What record does

- The input is an unpacked mission folder, its `mission.sqm`, or a packed `.pbo`. The tool reads the file content, so a packed mission works under any name.
- An unpacked mission packs to `<mission folder>.pbo` beside the mission folder. If that file exists, the run writes `recorded/<name>.pbo` beside the folder and prints both paths. If both files exist, the run stops and asks for `--out`.
- A packed mission packs to `recorded/<name>.pbo` beside the input. The original file stays. The tool keeps `mission.sqm` binarized and unchanged. It refuses a mission that carries a different recorder payload.
- `--out <folder>` overrides the destination.
- The tool backs up each file it changes, and prints the `Backup:` path. It then prints `Server mission file:` and `Client missions folder:`. The first line names the packed mission to upload to `MPMissions`. The second line names the detected Arma 3 Missions folder. When the tool finds no such folder, the line says so.
- `--local` copies the packed mission into the client missions folder and checks the copy. `--missions <folder>` chooses that folder yourself. Use both when the tool cannot detect the folder.

### What convert does

- The input is one log, one prepared `.pbo`, or one folder. An accepted name ends in `.rpt`, `.rpt.gz`, `.aar.gz`, `.brl`, `.log` or `.pbo`. A folder scan reads `.rpt`, `.log` and `.txt` files.
- A folder input takes the newest log that holds two rows: the end row `BAR1|[n,["end"` and the closing health row `BELLUM_RECORDER_HEALTH|END`.
- When no log finished a round, the tool takes the newest log that a server stop cut off. Such a log holds a heartbeat row, and recorded data within the fifteen seconds before that row.
- A `.pbo` input is a prepared single round, so convert it without `--session`.
- The tool prints `Output folder:` before it starts, then one `Exporting round <n>` line for each round.
- Without `--out`, the output folder is `replays` beside the log, or beside the folder you named. The tool prints the path. If it cannot create that folder, it uses `./replays` and says so.
- Each round writes one replay PBO and one `.pbo.json` receipt beside it.
- The receipt gains a `runtimeRevision` field, and the tool prints the same value as `Runtime revision <value>`. A replay keeps its own copy of the runtime. Reconvert the log to play a current runtime.
- A cut-off log adds three fields to the receipt: `truncated: true`, `endedAtMs`, and `reason: "no-end-marker"`. A complete log adds none of them. A cut-off log also prints a `SOURCE_QUALITY_WARNING Round <n>` line, and the line names the time the log ends.
- A `.log` input is staged as a temporary `.rpt` copy. The tool names the staged file.
- `--session <n>` converts one round. Without it, the tool converts every round in the log.
- `--recover` keeps damaged rows.
- A `.brl` input needs `BellumArchive.exe` in `producer\rpt`. That reader runs on Windows only. On Linux, convert the server log instead.
- `--game <path>` selects the Arma 3 installation for the animation files. `ARMA3_PATH` sets the same path once. Point it at a client installation. A dedicated-server package holds a different animation archive, and the converter cannot read it.
- `--node <path>` selects the Node.js runtime. `convert`, `record`, `prepare` and `replay` need Node.js 22 or later.
- Exit codes: `0` success, `2` usage, `3` a missing input, game or Node.js, `4` a failed conversion.

### What replay does

- `replay` checks the replay PBO and copies it into the Arma 3 missions folder. It prints `Replay folder:` and a reminder to enable the viewer mod.
- The tool finds that folder on Windows and in the Proton prefix on Linux. `--missions <folder>` chooses another folder. Give a destination or `--missions`, not both, because the tool refuses two destinations.
- The tool creates the destination folder when it is missing.
- `replay` compares the replay's runtime revision with the toolkit's. It prints one warning and still installs the replay when the two differ, or when the replay carries none. Read the warning, then reconvert the log to play the current runtime.
- `install-replay` is the old name. It still works, and it prints `install-replay is now replay.`

If the converter is missing, publish it:

```
pwsh -NoProfile -File scripts/publish-cli.ps1 -Runtime linux-x64
```

Use `-Runtime win-x64` for Windows, or `-Runtime all` for both. The output is `producer/cli/bin/<rid>/`.

## Viewer controls

The replay reads these keys. Press **Tab** when you need the mouse for the menus and the timeline.

| Key | Action |
| --- | --- |
| **Q** or **Z** | Move the free camera up or down. |
| **W**, **A**, **S**, **D** | Move the free camera forward, left, back or right. |
| **Left Shift** | Move faster. |
| **Space** | Pause or resume playback. |
| **Tab** | Open or close the replay menus. |
| **H** | Show or hide the HUD, for a clean view. |
| **V** | Toggle night vision. |
| **M** | Return to the free camera, and release a follow. |
| **F** | Follow the player selected in **Players**. |
| **Left** or **Right** arrow | Seek back or forward 15 seconds. |
| **K** | Select the shoulder camera. |
| **R** | Restore the recorded time of day. |
| **F9** or **F10** | Toggle bullet highlights or grenade arcs. |
| **1** to **4**, then the wheel | Set the wheel to speed, field of view, acceleration or smoothing. |

**Space** stops playback, and **Space** again releases it. In single player, the viewer sets the acceleration time to zero, so the whole world stops. Multiplayer cannot freeze the engine. There the viewer deletes the live effects and stops the sounds. The effects on screen before the pause do not return.

## Replay menus

| Menu | Controls |
| --- | --- |
| **Players** | Double-click a player to follow through timeline seeks. **Jump** moves once. **Back** restores the previous view. **Refresh** updates nearest-first ordering. |
| **Environment** | Drag the time slider to preview lighting. Adjust cloud, rain and fog, then choose **Apply weather**. Time and weather have separate restore buttons. |
| **Subject lights** | Select a palette, brightness and distance. Pin players or enable team colours and override individual assignments. |
| **Controls** | See the keys for playback, seeking, free camera, mounts, shoulder camera and lighting. |

## Watch or share

For Workshop installation, [subscribe to Drewski Replay Mod](https://steamcommunity.com/sharedfiles/filedetails/?id=3850818884) and enable it in Arma 3 Launcher. You can include it in your regular mod preset. For local installation, open **Viewer setup → Open mod location**. In Arma 3 Launcher, use **Mods → Local mod** to enable `viewer\@DrewskiReplayMod`. Load the original terrain and content preset. Use **Install replay** for the finished replay and open **Singleplayer → Scenarios**. To share, send the replay and identify the required mod preset. Keep the replay filename and terrain suffix.

For dedicated replay hosting, put the replay in the server's multiplayer missions folder. **Copy mod and key** installs the viewer mod and its public signature key. Load the viewer mod in the normal mod list on both host and client. The exported mission provides one spectator slot.

## Troubleshooting

- **No log found.** Check that the host ran the edited mission and that you selected its RPT.
- **Missing DRPortableDirect.** Enable the shared viewer mod and restart Arma. For any other missing mod, check the original terrain and gameplay preset.
- **A unit shows as a block.** The log holds a `DREWSKI_FALLBACK` line with the class name. Enable the mod that supplies the class. See [log lines](Server-admin-guide.md#log-lines).
- **Existing installation differs.** Keep the existing copy and follow the file-specific message in the job log. Choose a separate output folder when you test another build.
