# Record a clan operation and share the replay

**Server admins:** Use the Windows toolkit to prepare the mission before the operation. Use it again to convert the server log afterwards. The mission you upload to the server contains the recorder.

**Clan members:** If someone sent you a finished replay, skip to [Watch a replay on your own PC](#watch-a-replay-on-your-own-pc). You can watch with Arma 3, the shared viewer mod and the mods from the match. Only the admin needs the Windows toolkit.

## Before the operation

**Set up the clan mod preset once.** A *mod preset* is the list of mods Arma 3 Launcher enables together. Subscribe to [Drewski Replay Mod on Steam Workshop](https://steamcommunity.com/sharedfiles/filedetails/?id=3850818884). Enable it alongside the usual operation mods. Save the mod preset. Use the preset export option to share its HTML file with the clan. Members can then select the same mod preset for the match and the replay. The viewer mod supplies playback animations, even when the original mission used only vanilla Arma 3.

1. **Get the toolkit.** [Download the Windows toolkit ZIP](https://github.com/businessdrewski-hash/Drewski-Replay-Mod/releases/latest/download/Drewski-Replay-Tools-Windows-x64.zip). In File Explorer, right-click the downloaded ZIP, choose **Extract All**, then open **Drewski Replay Tools.exe** in the extracted folder. The converter needs access to an installed Arma 3 game folder for its animation files.
2. **Find the editable mission.** Open it in Arma 3’s Eden Editor and choose **Scenario → Open Scenario Folder**. The file you need is `mission.sqm`. Eden missions usually live under `Documents\Arma 3\missions` or `Documents\Arma 3 - Other Profiles\<profile>\missions`. If you only have a packed mission (`.pbo`), ask the mission maker for the editable folder.
3. **Build the mission your clan will play.** In the toolkit, open **Mission recorder**, select `mission.sqm`, and click **Check mission**. Under **Server deployment**, choose a folder for **Mission PBO destination**, then click **Install and export PBO**. Click **Open folder** to find the file to upload. A PBO is Arma’s packed mission. The toolkit backs up edited files beside the original mission folder.
4. **Run that mission on the server.** Upload it to **MPMissions** in the server’s Arma installation. If you rent a server, use your host’s file manager. If the server checks mod signatures, copy the public `.bikey` file from `@DrewskiReplayMod\keys` into the server’s `keys` folder. Do this before players join. Select the uploaded mission and launch it with your usual server mods. Leave logging enabled (remove `-noLogs` from the server launch options if present). The recorder starts automatically. By default, players briefly see **Recording enabled** near the top left. Try a short round before your first event. End it normally and follow the steps below.

## After the operation

1. **Get the host’s log.** An RPT is Arma’s log file. Choose the log from the server run that hosted the match. Its filename can be dated earlier than the mission if the server was already running. Keep the whole file, even if the mission ran twice.
   - **Dedicated server:** Look for the matching `arma3server*.rpt`. Check the host’s logs panel or the folder named by the server’s `-profiles` launch option. On a Windows server with the default location, check `%LOCALAPPDATA%\Arma 3` under the account that runs the server.
   - **Linux dedicated server:** This server build writes the recorder rows to the error stream. Capture both streams with a redirect. See [Linux server](#linux-server).
   - **Hosted from the in-game multiplayer menu:** On the PC that hosted, paste `%LOCALAPPDATA%\Arma 3` into File Explorer’s address bar. Find the `Arma3*.rpt` for that session.
2. **Convert the log.** If the converter runs on the host, open the RPT there. Otherwise, copy the whole RPT to the computer running the converter. In **Drewski Replay Tools.exe → Replay converter**, select that file, choose **Custom folder**, and pick an empty output folder. Click **Convert and export**. By default you get one **replay PBO per recorded round**. Check the report for incomplete rounds. Keep the RPT until you have checked the replays.
3. Click **Open export folder**. **Send the file ending in `.pbo`** to your clan and keep its full filename. The adjacent `.pbo.json` file is the conversion report. Tell members which operation mod preset to select, and include the preset for anyone who missed the match.

## Linux server

The recorder and the converter run on Linux. The converter is a .NET program named
`drewski-replay`. The desktop app is Windows only, so a Linux admin works from
the source tree. Run every command below as the account that owns the server
files.

### What the host needs

| Item | Why it is needed |
| --- | --- |
| Git | Gets the source tree. |
| .NET SDK 10 | Publishes the converter once. |
| PowerShell 7 | Runs the round-trip test script. |
| Node.js 22 or later | `convert`, `record`, `prepare` and `replay` call it for the packer. |
| Arma 3 client installation | The converter reads `Addons/anims_f_data.pbo`. A dedicated-server installation holds a different variant that it cannot read. |

Check each one:

```
git --version
dotnet --list-sdks
pwsh --version
node --version
```

### 1. Publish the converter

From the source root:

```
pwsh -NoProfile -File scripts/publish-cli.ps1 -Runtime linux-x64
```

The binary is `producer/cli/bin/linux-x64/drewski-replay`. It is self-contained,
so the server does not need .NET. Copy it somewhere on `PATH`, for example
`/usr/local/bin`, then check it:

```
drewski-replay --version
```

### 2. Install the recorder and pack the mission

`record` copies the recorder into the mission, adds the startup line to
`init.sqf`, backs up every file it changes and packs the mission. It needs no
PowerShell and no source tree. The input can be an unpacked Eden mission folder
or an already packed mission.

```
drewski-replay record /srv/arma/YourMission.Terrain
drewski-replay record /srv/arma/YourMission.Terrain.pbo
```

For a packed mission, `record` reads the members with the same PBO reader that
validates a replay. It writes the recorder beside `mission.sqm` and repacks the
result under the original name, so keep the terrain suffix. It does not read or
rewrite `mission.sqm`: that member stays binarized. A mission that already
carries a different recorder payload is refused.

A mission folder input writes `YourMission.Terrain.pbo` beside that folder. If a
file with that name is already there, the run writes into `recorded/` instead
and prints both paths. A packed mission input writes
`recorded/YourMission.Terrain.pbo` beside the input, so the original file stays
as it was. Add `--out <folder>` to pack into
another folder, for example the server's `MPMissions`. After packing,
`record` prints two destinations. The `Server mission file:` line names the
packed mission to upload to `MPMissions`. The `Client missions folder:` line
names the detected Arma 3 Missions folder. When the tool finds no such folder,
the line says so and names the options. Add `--local` to copy the packed
mission into that folder, and `--missions <folder>` to choose the folder
yourself. Use both options when the tool cannot detect the folder. The tool
prints the `Backup:` path of the files it changed. Keep logging enabled on the
server. The recorder writes to the server log.

### 3. Start the server with the log captured

Do not pass `-noLogs`. Logging is the recorder's output channel. A test run with
`-noLogs` produced no recorder row in the captured stream and none in
`server_console.log`. Enable logging for recorded operations. Remove the
captured file after the export. This server build writes the recorder rows to
the error stream. It writes the banner to standard output. Merge both streams
into one file named `server.rpt`.

```
cd "/srv/arma/Arma 3 Server"
./arma3server_x64 -server -config=server.cfg -profiles=/srv/arma/profiles \
    -autoInit > /srv/arma/logs/server.rpt 2>&1
```

Keep the `.rpt` name. The converter also accepts a `.log` capture. It stages a
temporary `.rpt` copy and removes it. `-autoInit` loads the first mission in
`server.cfg` only when the config sets `persistent = 1`. `-mpmissions` takes a
path relative to the server folder.

### 4. Convert the log

```
drewski-replay convert /srv/arma/logs
```

A folder input picks the newest log that holds both end markers of a finished
round. When no log finished a round, it accepts the newest log that a server
stop or a crash cut off: that log holds a heartbeat row and recorded data within
the fifteen seconds before it, and the converter marks the replay truncated and
names the time it ends. The converter prints `Output folder:` before it starts,
then one `Exporting round <n>` line for each round. It writes one replay PBO per
round, and a `.pbo.json` receipt beside each one. A cut-off log adds three fields
to the receipt: `truncated: true`, `endedAtMs` and `reason: "no-end-marker"`. A
complete log adds none of them. A cut-off log also prints a
`SOURCE_QUALITY_WARNING Round <n>` line that names the time the log ends.
The receipt gains a `runtimeRevision` field, and the converter prints the same
value as `Runtime revision <value>`. A replay carries its own copy of the viewer
runtime. A playback fix in a later toolkit never reaches a replay that already
exists. Reconvert the log to play the current runtime.
Without `--out`, the replay and its receipt go into `replays` beside the log. The
command above writes into `/srv/arma/logs/replays` and prints that path. If the
tool cannot create the folder, it uses `./replays` and says so. Add
`--out <folder>` to write somewhere else. The
converter finds an Arma 3 client installation on its own. Set `ARMA3_PATH` or
`--game <path>` to choose one. Add `--node <path>` when Node is not on `PATH`.

### 5. Check the replay

```
drewski-replay replay /srv/arma/replays/<name>.pbo
```

`replay` validates the replay, copies it into the Arma 3 missions folder and
prints that folder as `Replay folder:`. It finds the Proton prefix for the
Linux client. Add `--missions <folder>` to choose another folder. The receipt
reports the session, the terrain and the duration. Put the replay in
`MPMissions` for server playback. `install-replay` is the old name and still
works.
`replay` also compares the runtime revision in the replay with the one in this
toolkit. It prints one warning and still installs the replay when the two
differ, or when the replay carries none. Read the warning, then reconvert the
log to play the current runtime. A replay made with revision `20261212.1`
against a toolkit at `20261212.2` prints this line:

```
Replay runtime 20261212.1 differs from this toolkit's 20261212.2. Reconvert the log to play the current runtime.
```

A replay that predates the stamp carries no revision, and the line states the
toolkit's own value in place of the replay's:

```
This replay carries no runtime revision. This toolkit ships 20261212.2. Reconvert the log to play the current runtime.
```

A warning never changes the exit code. The warning goes to the error stream.

### 6. Test the whole pipeline

The repository ships a repeatable test. It copies the mission, installs the
recorder, starts the headless server, records one round, converts the log and
validates the replay PBO. It takes about three minutes.

```
pwsh -NoProfile -File validation/Test-LinuxRoundTrip.ps1 \
    -ServerDirectory "/srv/arma/Arma 3 Server" \
    -GameDirectory "/path/to/Arma 3"
```

Exit code `0` means the pipeline works on this host. Add `-KeepArtifacts` to
keep the log and the replay for inspection. The script removes the temporary
mission folder on success and on failure. Add `-TimeoutSeconds 600` when the
server is slow to start.

### 7. Play a replay on Linux

Arma 3 under Proton keeps the game's Documents folder inside the prefix. It is
the folder that `replay` prints:

```
.../steamapps/compatdata/107410/pfx/drive_c/users/steamuser/Documents/Arma 3/Missions
```

Enable `@DrewskiReplayMod` in the launcher with the match's mod preset. Then
open **Singleplayer → Scenarios**. Proton playback has not been tested.

### Replay settings

Four variables control the viewer. Three set the load-time preparation, which
runs before the first playback frame. One controls the object pool.

| Variable | Default | Effect |
| --- | --- | --- |
| `BRP_warmup` | `true` | Set it to `false` to skip the warm-up. The viewer keeps a value that the mission set first. It then logs `DREWSKI_WARMUP\|skipped=true`. |
| `BRP_pageCacheCap` | `8388608` (8 MiB) | The byte cap for the page cache. The viewer sets this value itself in `replay\warmup.sqf`, before the first frame. A value in the mission has no effect. Above the cap the viewer reads each page on demand. |
| `BRP_warmBudgetMs` | `10000` | The deadline for the class pass, in milliseconds. The viewer sets this value itself in `replay\warmup.sqf`. The class pass runs first and owns the whole budget. |
| `BRP_warmAnims` | `false` | Set it to `true` to warm the animation clips. The pass is off because no per-clip cost was measurable, and the animation table loads at boot. |
| `BRP_pool` | `true` | The viewer reuses an actor or a vehicle when a chunk unloads or a seek moves away. Set it to `false` to delete the object as before. |

The pool holds 96 objects in total and 8 objects for each class. A reused object
keeps its class and its event handlers. The viewer clears every variable it set
before it parks the object, so the object starts as blank as a new one. A parked
object sits off the map and does not render.

### Log lines

The recorder and the viewer write lines that start with `DREWSKI_`. Read them in
the log of the machine that ran the recorder, or the replay.

The recorder writes these lines when a mission starts:

| Line | Meaning |
| --- | --- |
| `DREWSKI_CAPTURE_CAPS\|v2\|game=<build>\|build=<build>\|tickMs=<n>\|writer=<native\|rpt>` | The recorder started. It names the game build, the capture tick in milliseconds and the writer. |
| `DREWSKI_MISSION_OBJECTS\|captured=<n>` | The recorder took a snapshot of `<n>` static mission objects. |
| `DREWSKI_HIDDEN_TERRAIN\|captured=<n>\|failed=<n>\|complete=<true\|false>\|tiles=<n>/<n>\|elapsedSeconds=<n>` | The hidden terrain survey ended. `complete=false` means the survey did not read every tile. |

The recorder also writes these lines at the start and at the end of a round.
They name the engine capability and the capture totals for the round:

| Line | Meaning |
| --- | --- |
| `BELLUM_ENGINE\|version=<v>\|projectiles=available` | The engine is Arma 3 2.10 or later. The recorder captures a thrown or script-created projectile, as well as a fired round. |
| `BELLUM_ENGINE\|version=<v>\|projectiles=unavailable\|minVersion=2.10` | The engine is older than 2.10. The recorder captures every other event, but not a thrown or script-created projectile. Run Arma 3 2.10 or later to capture it. The next line reads `BELLUM_ENGINE\|consequence=a thrown or script-created projectile is not captured`. |
| `BELLUM_ENGINE\|version=<v>\|projectiles=unknown` | The recorder could not read the engine version, so it leaves projectile capture on. An unknown version is no proof that the event is missing. |
| `BELLUM_RECORDER_HEALTH\|END\|loss=<reasons>\|projectiles=seen:<n>,claimed:<n>,rejected:<n>,deduped:<n>\|localDropped:<n>` | The recorder ended the round. It names the dropped rows and the capture totals for the round. |

`<v>` reads as `<major>.<minor>.<build>`, for example `2.10.152`. When the
version did not read, `<v>` holds the raw engine value.

The closing health line explains each count:

| Field | Meaning |
| --- | --- |
| `loss` | One pair per drop reason, as `[[<reason>,<n>],...]`. It reads `[]` when the recorder dropped no rows. |
| `seen` | The projectiles that `ProjectileCreated` reported to the recorder. |
| `claimed` | The projectiles the recorder took. A shot taken on the fired path counts here too. |
| `rejected` | A created projectile that the recorder skipped. The projectile had no shooter, the shooter had no recorder identity, or the pending list was full. |
| `deduped` | A created projectile that the fired path had already claimed. The recorder counts it and skips it. A weapon round reaches both paths. |
| `localDropped` | The local events that the recorder could not keep. It covers a full queue, a full trace table and a trace that ran past its limit. It also covers a lost owner, a carrier that left the machine and a projectile type name over 128 characters. |

The counts belong to the server machine. The recorder keeps one count on each
machine, and only the server writes this line. In a healthy round, `rejected` and
`localDropped` stay at or near zero, `loss` reads `[]`, and `deduped` stays close
to `seen`. `seen` much larger than `claimed`, with `rejected` high, means the
capture is missing projectiles. Check the `BELLUM_ENGINE` line above.

The viewer writes these lines when a replay runs. The first rows name a class or
a model that the current mod set does not supply. The last rows report the load
work and the effect cost.

| Line | Meaning |
| --- | --- |
| `DREWSKI_FALLBACK\|class=<class>\|model=<model\|none>` | A class is missing. The viewer drew the recorded model, or a block when the model is also missing. It writes the line once per class. |
| `DREWSKI_MISSION_OBJECTS\|missing=<class>\|<model>` | A static mission object could not be created. |
| `DREWSKI_MISSION_OBJECTS\|restored=<n>/<n>` | The viewer restored `<n>` of the recorded static mission objects. |
| `DREWSKI_HIDDEN_TERRAIN\|restored=<n>\|missing=<n>` | The viewer hid `<n>` recorded terrain objects and did not find `<n>`. |
| `DREWSKI_CREW\|faction=<faction>\|none` | No crew class matched the faction, so the viewer draws no crew. It writes the line once per faction. |
| `DREWSKI_POWER\|class=<class>\|air=transform-driven\|engineController=off\|reason=native engine start crashes the client` | The viewer flies an aircraft by its recorded transform alone, with no native engine controller. Starting the engine on an aircraft whose pilot seat holds a recorded puppet crashes the client. The viewer writes the line once per class. |
| `DREWSKI_MISSILES\|fallback=<ammo>` | A missile class has no model in the current mod set. |
| `DREWSKI_MISSILES\|paths=<n>\|segments=<n>` | The viewer built its missile path table. It names the path count and the segment count. |
| `DREWSKI_LAUNCHER_SMOKE\|missing=<class>` | The back-blast cloud class is absent, so the replay draws no launcher smoke. |
| `DREWSKI_DUST\|no CfgDustEffectsCar or CfgDustEffectsTank` | The mod set has no dust configuration, so the replay draws no vehicle dust. |
| `DREWSKI_WHIZZ\|sample=<sample>` | The viewer uses `<sample>` for the supersonic crack of a passing round. |
| `DREWSKI_WHIZZ\|no sample in CfgAmmo BulletBase` | `CfgAmmo BulletBase` has no crack sample, so the replay plays none. |
| `DREWSKI_POSEPACK\|probe-miss=<name>` | An animation that the pose pack expects is absent, so that pose falls back. |
| `DREWSKI_BUILDING_STATES\|channels=<n>` | The viewer drives `<n>` building state tracks. |
| `DREWSKI_PAGES\|cached=<true\|false>\|bytes=<n>\|pages=<n>\|ms=<n>` | The viewer read every page before playback. It names the cache state, the bytes held, the page count and the time. |
| `DREWSKI_PAGES\|indexes=<n>\|retained=<true\|false>\|chunks=<n>\|ms=<n>` | The viewer prepared the chunk indexes. `retained=false` means it kept no index, because the page cache turned off. |
| `DREWSKI_PAGES\|cached=false\|capBytes=<n>\|onDemand=true` | The pages passed the cap, so the viewer dropped the cache and reads each page on demand. |
| `DREWSKI_PAGES\|chunk=<n>\|error=<text>` | One chunk index failed to prepare. Playback continues without it. |
| `DREWSKI_WARMUP\|classes=<n>\|anims=<n>\|sounds=<n>\|particles=<n>\|ms=<n>` | The warm-up ended. It names the prepared object classes, animations, sounds and particle classes, and the time. When the deadline stopped the class pass, the line adds `\|budget=hit\|unwarmed=<n>`, where `<n>` is the count the pass did not reach. |
| `DREWSKI_WARMUP_UNWARMED\|classes=<class>,<class>` | The deadline stopped the class pass. The line names up to ten classes that stayed cold, separated by commas. |
| `DREWSKI_POOL\|created=<n>\|reused=<n>\|released=<n>\|pooled=<n>` | The viewer wrote this line every 30 seconds during playback. It names the objects created, reused, released and held in the pool. The viewer writes no line while `BRP_pool` is `false`. |
| `DREWSKI_WARMUP\|skipped=true` | `BRP_warmup` is false, so the viewer skipped the warm-up. |
| `DREWSKI_WARMUP\|error=<text>` | The warm-up stopped on this error. Playback continues. |
| `DREWSKI_EFFECT_BUDGET\|deferred=<n>\|queue=<n>` | Effect spawning is capped at two events per frame. `deferred` counts the events held back since the last line, and `queue` counts the events still waiting. The viewer writes the line at most once in five seconds. |
| `DREWSKI_ENV\|drift=<value>\|applied=<value>\|engine=<value>\|count=<n>` | Another system in the mission replaced a recorded environment value, so the viewer put the recorded value back. `drift` names the value: `wind`, `overcast`, `fog`, `rain`, `waves` or `lightnings`. `applied` is the recorded target, `engine` is what the engine held, and `count` is the number of values put back since the previous line. The viewer writes the line at most once in 30 seconds. |
| `DREWSKI_ENV\|note=<text>` | The viewer wrote this line once, before the first drift line, to explain why it reasserts the recorded values. |

#### Summarise a viewer log

The viewer writes one timing line every five seconds. Run the analyser on the
log of a playback session:

```
node validation/analyse-viewer-log.cjs <rpt>
```

The script prints a `Viewer log summary` block with these parts:

| Part | Meaning |
| --- | --- |
| `timing samples`, `viewer samples`, `animation samples` | The count of each line type that the run wrote. |
| `lines read`, `skipped` | The total line count, and the lines that did not parse. |
| `peaks per phase (ms)` | The highest value and the 95th percentile of each phase. The phase names come from the timing line: `frame gap`, `total replay`, `event`, `actors` and `effects`. |
| `lowest fps`, `highest fps` | The frame rate range of the run. |
| `range m` | The lowest and highest camera view range, in metres. |
| `pitch draw peak ms` | The highest value and the 95th percentile of the pitch drawing cost. |
| `actors active` | The lowest and highest count of active actors. |
| `DREWSKI lines` | The count of each `DREWSKI_` tag in the log, or `none`. |

| Exit code | Meaning |
| --- | --- |
| `0` | The log holds timing lines, and the script printed the summary. |
| `2` | The file is missing, or the script cannot read it. |
| `3` | The log holds no timing lines, so the run did not reach playback. |

The analyser needs Node.js. Give it the path to the `.rpt` file.

### If the Linux pipeline fails

| Symptom | Cause and fix |
| --- | --- |
| Exit code `3` | A missing input, game folder or Node.js. Check the path, and point `--game` at a client installation. |
| Exit code `4` | The conversion failed. Read the message above it and keep the log file. |
| The converter finds no finished round | The log holds no `BAR1|[n,["end"` row or no `BELLUM_RECORDER_HEALTH|END` row. Capture both streams for the whole round. |
| A missing model or class in game | A mod folder name differs in case from the `-mod=` value. Match the folder on disk exactly. |
| No replay after a round | The server ran with `-noLogs`, or the mission had no recorder. The recorder needs logging enabled. |
| `Couldn't find a valid ICU package` | The container image has no ICU. Install `libicu72` or use the sidecar image. |
| The server starts but loads no mission | `-autoInit` needs `persistent = 1` in `server.cfg`. |
| The server dies at mission start | `*** longjmp causes uninitialized stack frame ***: terminated` or `*** stack smashing detected ***: terminated` in the server log. The process aborted inside the Steam client library, and not in the replay. The line `SteamAPI_Init(): Loaded ...` names the library that the server took. When it names `~/.local/share/Steam/linux64/steamclient.so`, the server used the library of the desktop Steam installation. The abort follows `Connected to Steam servers`, before any mission script runs. Host the server on a machine without the desktop Steam client, and check that the log says `Loaded local 'steamclient.so'`. |
| The mission restarts in a loop | The log repeats `No entry 'bin\config.bin/CfgWorlds.<world>'`. The replay's world is not installed on the server. The engine ends each mission just after it starts, and `-autoInit` starts it again. Install the terrain that the recording used, as a mod folder that the server loads. |

### Server-side export sidecar

A unit that runs Arma in Docker can convert on the host. The sidecar runs as a
second container beside the Arma container, reads the shared log, and writes
finished replay PBOs to an `exports` folder that SFTP can reach.

1. **Share the log.** Start the Arma container so that both streams reach one
   file, named `server.rpt`. This build writes the recorder rows to the error
   stream, so one redirect is not enough:

   ```
   sh -c 'exec ./arma3server_x64 -server -config=/arma/server.cfg \
       -profiles=/logs/profiles -mpmissions=drewski-mission/missions -autoInit \
       > /logs/server.rpt 2>&1'
   ```

   `exec` keeps the server process id, so a stop signal reaches Arma. Mount the
   same `logs` folder into the Arma container. `-mpmissions` accepts only a path
   relative to the server directory, so copy the mission beside the server
   binary first.
2. **Run the sidecar.** It needs four mounts: the log read-only, an `exports`
   folder, a `state` folder, and a client installation or just its
   `Addons/anims_f_data.pbo` read-only. The dedicated server package animation
   file is a different variant and cannot feed the bake.

   ```
   docker build -f producer/sidecar/Dockerfile -t drewski-replay-sidecar .
   docker run -d --restart unless-stopped \
     -v /srv/arma/logs:/logs:ro -v /srv/arma/exports:/exports -v /srv/arma/state:/state \
     -v "/path/to/Arma 3/Addons/anims_f_data.pbo:/game/Addons/anims_f_data.pbo:ro" \
     drewski-replay-sidecar
   ```

   `producer/sidecar/docker-compose.example.yml` shows both services. The
   container never uses the Docker socket. The image is pinned, because the replay
   hash depends on the container's compression library.

   Run the sidecar as the SFTP account, or SFTP cannot replace the files it
   writes. Use `--user "$(id -u):$(id -g)"`, or the `user:` value in compose,
   and make the host `exports` and `state` folders writable by that account:
   `install -d -o "$UID" -g "$GID" -m 0750 exports state`. The image has no
   built-in user id.
   A log that a server stop cut off is converted too. The sidecar takes the last
   `BELLUM_RECORDER_HEALTH|<ms>|` row and requires a counted data row at or after
   `<ms> - 15 s`, then converts once the file has been unchanged for the
   stability window (`--stable-ms`, five seconds by default). The receipt records
   `truncated: true`, `endedAtMs` and `reason: no-end-marker`, and the log line
   names the cut-off time. A log that finished still converts at once on its end
   row and closing health marker, and a heartbeat with no data behind it never
   converts.
3. **Download the replay.** Point SFTP at the host folder behind `exports`. Each
   round adds one replay and one `.pbo.json` receipt. The sidecar never overwrites
   an existing file, and its state file stops a restart from publishing the same
   replay twice.

A host that runs Arma with `-noLogs`, hides the log from the container, or
allows no second container has no export here. Download the log and convert it
on a PC with a client installation instead. The sidecar logs `failed` and names
the missing log.

### Containers and Proton

The converter is a self-contained binary. Any container with a writable temporary folder runs it. Mount the folders it needs:

| Folder | Container path |
| --- | --- |
| Arma 3 client installation | `/arma` |
| Server log | `/logs` |
| Output folder | `/replays` |

```
docker run --rm -v "/path/to/Arma 3:/arma:ro" -v /srv/arma/logs:/logs:ro -v /srv/arma/replays:/replays \
    <image with drewski-replay> convert --input /logs/server.rpt --out /replays --game /arma
```

Arma 3 under Proton keeps the game's Documents folder inside the Proton prefix. Replays go to `steamapps/compatdata/107410/pfx/drive_c/users/steamuser/Documents/Arma 3/Missions`. Proton playback is not verified.

## Watch a replay on your own PC

1. In **Arma 3 Launcher → Mods**, select the clan’s **mod preset for that operation**. If the admin sent you a preset file, choose **Preset → Import**. If the mod preset is missing the viewer mod, [subscribe to Drewski Replay Mod](https://steamcommunity.com/sharedfiles/filedetails/?id=3850818884). Enable it under **Mods**. Let Steam finish downloading before you launch.
2. In your **Steam Library**, right-click **Arma 3 → Manage → Browse local files**. Open **Missions** in that folder (create it if needed) and copy the replay PBO directly into it. For example, an Altis replay might end up at `Arma 3\Missions\Replay.Altis.pbo`.
3. Launch Arma 3 and open **Singleplayer → Scenarios**. Select the replay and click **Play**. Press **Tab** for replay menus and controls.

A replay needs the mods from the recorded match. When a mod is missing, the
class name appears in a `DREWSKI_FALLBACK` line in the log. The unit then draws
as a block, because the class and its model are both absent. Enable the missing
mod and open the replay again. See [Log lines](#log-lines).

**Received a mission folder containing `mission.sqm`?** If you put that folder in your Arma profile’s `missions` folder under Documents, the game may show it only in the Eden Editor. From the main menu, choose **Editor**, select the mission’s terrain, then use **Scenario → Open** to load it. Choose **Play → Play in Singleplayer** to watch.

## If something goes wrong

| Symptom | First thing to check |
| --- | --- |
| Converter finds no log | Did the host run the newly exported mission? Did you select the host’s RPT from that session? |
| Missing `DRPortableDirect` | Enable Drewski Replay Mod in the Launcher and restart Arma. |
| Missing map, vehicles or equipment | Select the original match’s mod preset and let Steam finish downloading its mods. |
| Replay missing from Scenarios | Check that the replay is directly in the game’s **Missions** folder. Keep its original filename. |

For local viewer mod installation and other export options, see the [toolkit guide](Using%20the%20toolkit.md).
