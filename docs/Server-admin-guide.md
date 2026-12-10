# Record a clan operation and share the replay

**Server admins:** Use the Windows toolkit to prepare the mission before the operation and convert the server log afterward. The mission you upload to the server contains the recorder.

**Clan members:** If someone sent you a finished replay, skip to [Watch a replay on your own PC](#watch-a-replay-on-your-own-pc). You can watch with Arma 3, the shared viewer mod and the mods from the match. Only the admin needs the Windows toolkit.

## Before the operation

**Set up the clan mod preset once.** A *mod preset* is the list of mods Arma 3 Launcher enables together. Subscribe to [Drewski Replay Mod on Steam Workshop](https://steamcommunity.com/sharedfiles/filedetails/?id=3850818884), enable it alongside the usual operation mods, and save the mod preset. Use the preset export option to share its HTML file with the clan. Members can then select the same mod preset for the match and the replay. The viewer supplies playback animations, even when the original mission used only vanilla Arma 3.

1. **Get the toolkit.** [Download the Windows toolkit ZIP](https://github.com/businessdrewski-hash/Drewski-Replay-Mod/releases/latest/download/Drewski-Replay-Tools-Windows-x64.zip). In File Explorer, right-click the downloaded ZIP, choose **Extract All**, then open **Drewski Replay Tools.exe** in the extracted folder. The converter needs access to an installed Arma 3 game folder for its animation files.
2. **Find the editable mission.** Open it in Arma 3’s Eden Editor and choose **Scenario → Open Scenario Folder**. The file you need is `mission.sqm`. Eden missions usually live under `Documents\Arma 3\missions` or `Documents\Arma 3 - Other Profiles\<profile>\missions`. If you only have a packed mission (`.pbo`), ask the mission maker for the editable folder.
3. **Build the mission your clan will play.** In the toolkit, open **Mission recorder**, select `mission.sqm`, and click **Check mission**. Under **Server deployment**, choose a folder for **Mission PBO destination**, then click **Install and export PBO**. Click **Open folder** to find the file to upload. A PBO is Arma’s packed mission file. The toolkit backs up edited files beside the original mission folder.
4. **Run that PBO on the server.** Upload it to **MPMissions** in the server’s Arma installation. If you rent a server, use your host’s file manager. If the server checks mod signatures, copy the public `.bikey` file from `@DrewskiReplayMod\keys` into the server’s `keys` folder before players join. Select the uploaded mission and launch it with your usual server mods. Leave logging enabled (remove `-noLogs` from the server launch options if present). Recording starts automatically. By default, players briefly see **Recording enabled** near the top left. Try a short round before your first event, end it normally, and follow the steps below.

## After the operation

1. **Get the host’s log.** An RPT is Arma’s log file. Choose the log from the server run that hosted the match. Its filename can be dated earlier than the mission if the server was already running. Keep the whole file, even if the mission ran twice.
   - **Dedicated server:** Look for the matching `arma3server*.rpt`. Check the host’s logs panel or the folder named by the server’s `-profiles` launch option. On a Windows server with the default location, check `%LOCALAPPDATA%\Arma 3` under the account that runs the server.
   - **Linux dedicated server:** This server build writes the recorder rows to the error stream. Capture both streams with a redirect. See [Linux server](#linux-server).
   - **Hosted from the in-game multiplayer menu:** On the PC that hosted, paste `%LOCALAPPDATA%\Arma 3` into File Explorer’s address bar and find the `Arma3*.rpt` for that session.
2. **Convert the log.** If the converter runs on the host, open the RPT there. Otherwise, copy the whole RPT to the computer running the converter. In **Drewski Replay Tools.exe → Replay converter**, select that file, choose **Custom folder**, and pick an empty output folder. Click **Convert and export**. By default you get one **replay PBO per recorded round**. Check the report for incomplete rounds and keep the RPT until you’ve checked the replays.
3. Click **Open export folder**. **Send the file ending in `.pbo`** to your clan and keep its full filename. The adjacent `.pbo.json` file is the conversion report. Tell members which operation mod preset to select, and include the preset for anyone who missed the match.

## Linux server

The recorder and the converter run on Linux. The converter is a .NET tool named
`drewski-replay`. The desktop app is Windows only, so a Linux admin works from
the source tree. Run every command below as the account that owns the server
files.

### What the host needs

| Item | Why it is needed |
| --- | --- |
| Git | Gets the source tree. |
| .NET SDK 10 | Publishes the converter once. |
| PowerShell 7 | Runs the recorder installer and the test script. |
| Node.js 22 or later | `convert`, `prepare` and `install-replay` call it for the packer. |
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

### 2. Install the recorder into the mission

Point `-MissionPath` at the unpacked Eden mission folder. The installer writes a
`bellum` folder beside the mission and backs up the files it changes.

```
pwsh -NoProfile -File recorder/Install-Recorder.ps1 \
    -MissionPath /srv/arma/missions-src/YourMission.Terrain
```

### 3. Pack the mission for the server

A mission with a recorder must be packed after step 2.

```
drewski-replay prepare /srv/arma/missions-src/YourMission.Terrain \
    /srv/arma/Arma 3 Server/mpmissions
```

Copy the resulting `.pbo` to `MPMissions` on the server. The destination in the
command above is the folder that receives the PBO, so you can pack straight into
the server's `mpmissions` folder, or pack on a workstation and upload the file.

### 4. Start the server with the log captured

Do not pass `-noLogs`. Logging is the recording channel: a test run with
`-noLogs` produced no recorder row in the captured stream and none in
`server_console.log`. Enable logging for recorded operations, and remove the
captured file after the export. This server build writes the recorder rows to
the error stream and the banner to standard output, so merge both streams into
one file named `server.rpt`.

```
cd "/srv/arma/Arma 3 Server"
./arma3server_x64 -server -config=server.cfg -profiles=/srv/arma/profiles \
    -autoInit > /srv/arma/logs/server.rpt 2>&1
```

Keep the `.rpt` name. The converter rejects a file ending in `.log`. `-autoInit`
loads the first mission in `server.cfg` only when the config sets
`persistent = 1`. `-mpmissions` takes a path relative to the server folder.

### 5. Convert the log

```
drewski-replay convert --input /srv/arma/logs/server.rpt --out /srv/arma/replays \
    --game "/path/to/Arma 3"
```

The tool writes one replay PBO per round and a `.pbo.json` receipt beside it.
Point `--game` at an Arma 3 client installation. Set `ARMA3_PATH` instead of
`--game` to reuse one path. Without either, the tool searches its own folder, an
installation beside it and the Steam library folders. Add `--node <path>` when
Node is not on `PATH`.

### 6. Check the replay

```
drewski-replay install-replay /srv/arma/replays/<name>.pbo /srv/arma/check
```

This validates the PBO and copies it into an empty folder. The receipt reports
the session, the terrain and the duration. Put the PBO in `MPMissions` for
server playback, or in the client `Missions` folder for singleplayer.

### 7. Test the whole pipeline

The repository ships a repeatable test. It copies the mission, installs the
recorder, starts the headless server, records one round, converts the log and
validates the replay PBO. It takes about three minutes.

```
pwsh -NoProfile -File validation/Test-LinuxRoundTrip.ps1 \
    -ServerDirectory "/srv/arma/Arma 3 Server" \
    -GameDirectory "/path/to/Arma 3"
```

Exit code `0` means the pipeline works on this host. Add `-KeepArtifacts` to
keep the log and the PBO for inspection. The script removes the temporary
mission folder on success and on failure. Add `-TimeoutSeconds 600` when the
server is slow to start.

### 8. Play a replay on Linux

Arma 3 under Proton keeps the game's Documents folder inside the prefix. Copy
the PBO into:

```
.../steamapps/compatdata/107410/pfx/drive_c/users/steamuser/Documents/Arma 3/Missions
```

Enable `@DrewskiReplayMod` in the launcher with the recording's mod preset, then
open **Singleplayer → Scenarios**. Proton playback has not been tested.

### If the Linux pipeline fails

| Symptom | Cause and fix |
| --- | --- |
| Exit code `3` | A missing input, game folder or Node.js. Check the path, and point `--game` at a client installation. |
| Exit code `4` | The conversion failed. Read the message above it and keep the log file. |
| The converter refuses the log | The file ends in `.log`. Rename the captured stream to `server.rpt`. |
| A missing model or class in game | A mod folder name differs in case from the `-mod=` value. Match the folder on disk exactly. |
| No replay after a round | The server ran with `-noLogs`, or the mission had no recorder. Logging is the recording channel. |
| `Couldn't find a valid ICU package` | The container image has no ICU. Install `libicu72` or use the sidecar image. |
| The server starts but loads no mission | `-autoInit` needs `persistent = 1` in `server.cfg`. |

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
   container never uses the Docker socket. The image is pinned, because the PBO
   hash depends on the container's compression library.

   Run the sidecar as the SFTP account, or SFTP cannot replace the files it
   writes. Use `--user "$(id -u):$(id -g)"`, or the `user:` value in compose,
   and make the host `exports` and `state` folders writable by that account:
   `install -d -o "$UID" -g "$GID" -m 0750 exports state`. The image has no
   built-in user id.
3. **Download the replay.** Point SFTP at the host folder behind `exports`. Each
   round adds one PBO and one `.pbo.json` receipt. The sidecar never overwrites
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

1. In **Arma 3 Launcher → Mods**, select the clan’s **mod preset for that operation**. If the admin sent you a preset file, choose **Preset → Import**. If the mod preset is missing the viewer, [subscribe to Drewski Replay Mod](https://steamcommunity.com/sharedfiles/filedetails/?id=3850818884) and enable it under **Mods**. Let Steam finish downloading before you launch.
2. In your **Steam Library**, right-click **Arma 3 → Manage → Browse local files**. Open **Missions** in that folder (create it if needed) and copy the replay PBO directly into it. For example, an Altis replay might end up at `Arma 3\Missions\Replay.Altis.pbo`.
3. Launch Arma 3 and open **Singleplayer → Scenarios**. Select the replay and click **Play**. Press **Tab** for replay menus and controls.

**Received a mission folder containing `mission.sqm`?** If you put that folder in your Arma profile’s `missions` folder under Documents, it may appear only in the Eden Editor. From the main menu, choose **Editor**, select the mission’s terrain, then use **Scenario → Open** to load it. Choose **Play → Play in Singleplayer** to watch.

## If something goes wrong

| Symptom | First thing to check |
| --- | --- |
| Converter finds no recording | Did the host run the newly exported mission, and did you select the host’s RPT from that session? |
| Missing `DRPortableDirect` | Enable Drewski Replay Mod in the Launcher and restart Arma. |
| Missing map, vehicles or equipment | Select the original match’s mod preset and let Steam finish downloading its mods. |
| Replay missing from Scenarios | Check that the PBO is directly in the game’s **Missions** folder and still has its original filename. |

For local addon installation and other export options, see the [toolkit guide](Using%20the%20toolkit.md).
