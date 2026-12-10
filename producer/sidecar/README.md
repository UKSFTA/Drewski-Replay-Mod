# Replay export sidecar

Watches the server log and publishes replay PBOs. The container runs beside the
Arma server, converts with the `drewski-replay` tool, and writes finished replays
to a mounted `exports/` folder that SFTP can reach. No Docker socket is used and
nothing is written into the game installation.

Design record: `docs/adr/0001-server-side-export.md`.

## What it needs

| Mount | Purpose |
| --- | --- |
| `/logs` (read-only) | The recorder log, named `server.rpt` |
| `/exports` | Where PBOs and `.pbo.json` receipts are published |
| `/state` | State file with the log offset and published hashes |
| `/game` (read-only) | A client installation, or just `Addons/anims_f_data.pbo` |

The animation archive must come from a client installation. The dedicated
server package ships its own `addons/anims_f_data.pbo`, but it is a different
BMTR variant and the bake cannot read it. Mount one file:

```
-v "/path/to/Arma 3/Addons/anims_f_data.pbo:/game/Addons/anims_f_data.pbo:ro"
```

## Build and run

```
docker build -f producer/sidecar/Dockerfile -t drewski-replay-sidecar .
docker run --rm \
  -v ./logs:/logs:ro -v ./exports:/exports -v ./state:/state \
  -v "/path/to/Arma 3/Addons/anims_f_data.pbo:/game/Addons/anims_f_data.pbo:ro" \
  drewski-replay-sidecar --once
```

Without `--once` the container polls every ten seconds and stays up. The
defaults are `/logs/server.rpt`, `/exports`, `/game` and
`/state/state.json`. `docker-compose.example.yml` shows both services.

## Three runtime facts

1. **The log must be named `.rpt`.** The converter accepts `.rpt`, `.rpt.gz`,
   `.aar.gz`, `.brl` and prepared `.pbo` files, and exits 3 for any other name.
   The sidecar refuses another extension before it converts.
2. **The recorder writes to the error stream.** This server build writes the
   recorder rows to the error stream and the banner to the output stream, so the
   server container merges both into `/logs/server.rpt` and keeps the server
   process id:

   ```
   sh -c 'exec ./arma3server_x64 ... > /logs/server.rpt 2>&1'
   ```

   `exec` matters: with a pipe through `tee`, the shell stays as the container
   process and SIGTERM never reaches Arma.
3. **`-mpmissions` takes a server-relative path.** Copy the mission beside the
   server binary and pass `-mpmissions=<-folder>/missions`. An absolute path is
   rejected.

## How it decides

| Log line | Meaning |
| --- | --- |
| `seen <log> waiting for stability` | The file changed less than `--stable-ms` ago |
| `seen <log> ... no end marker yet` | The recorder has not finished the session |
| `converted <pbo> (linked, receipt linked, sha256 ...)` | Published into `exports/` |
| `skipped <pbo> already published` | The same hash is already in the state file |
| `seen log truncated or rotated, resetting offset` | A new or shorter log is handled from the start |
| `failed ...` | Missing log, unsupported extension, conversion or publish error |

The end of a session is `BAR1|[<n>,[""end"",` together with
`BELLUM_RECORDER_HEALTH|END`. A log without both is left alone, so a partial
write never becomes a replay.

The state file keeps a byte offset per log and every published PBO hash. A
restart, a second run or a rotated log therefore cannot publish the same replay
twice. Publishing itself never overwrites: a hard link refuses an existing name
and an exclusive copy covers a cross-device publish, the same contract as
`scripts/mission-files.cjs`.

## Downloading the replay

Point SFTP at the host folder behind `/exports`. The PBO keeps its name, so
copy it into the client `Missions` folder and open **Singleplayer → Scenarios**.
The `.pbo.json` receipt records the session, terrain, duration and warnings.

## Exit codes

`0` success, `2` usage, `3` a missing tool or exports folder, `4` a failed
conversion or a missing log in `--once` mode.

## Tests

```
node producer/sidecar/tests/watch.cjs --fixture <recorded server log> --game "/path/to/Arma 3"
```

The fixture is a recorded log and is not committed. The cases cover a complete
log, a second run that skips, a partial log, an unstable log, an unsupported
extension and the duplicate publish guard.

## Reproducibility

One host produces the same PBO from the same log and the same client animation
file. Across hosts the SHA-256 can differ while every receipt field stays
identical. The replay pages are deflate-compressed, and the compressed bytes
depend on the zlib build that Node links: the official Node image links zlib 1.4
and a Debian Node links zlib-ng 1.3.1. Both inflate to the same content, so the
replay is the same. Publish a given log from one environment, and compare hashes
only inside one environment. The state file keeps the byte offset, so moving the
sidecar to another host does not reconvert old logs.

A container without ICU aborts the tool on its first date access. The image
installs `libicu72` for that reason; keep it if the base image changes.

## Limitations

- A host that runs Arma with `-noLogs`, or hides the log from the container,
  gets no export. The sidecar logs `failed missing log` and names the path.
- A panel-only host that cannot run a second container has no path here.
  Download the log and convert on a PC with a client installation instead.
- One Arma container per log. Two servers writing one file will confuse the
  offset; give each its own log and its own state file.
