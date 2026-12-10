# 0001 - Server-side replay export

- Status: accepted
- Date: 2026-12-10
- Issue draft: `server-side-export-issue.md` (notes, not in the repository)

## Context

The recorder runs on the server, but the replay pipeline still needs a desktop.
An admin takes the server log, converts it, and packs the replay PBO. The goal is
for the server to produce the finished replay file, so the admin downloads a PBO
and shares it.

Capture is unchanged. The recorder still collects owner-local data such as
animation, equipment and precise transforms from the clients. "Server-side" here
means the export step. A server-only capture would lose that detail.

`producer/export.cjs` bakes animation pages from
`Addons/anims_f_data.pbo`. The client file (234 MB) decodes. The dedicated
server package ships its own `addons/anims_f_data.pbo` (112 MB) which is a
different BMTR variant: every sampled clip fails to decode at
`producer/bake/lib/formats.cjs`, so the bake cannot use it.

Rented and managed hosts limit what can run. Some expose a panel only, some an
SFTP account, few allow a second process or a native extension. The mod cannot
force a host to expose the profile folder or load a `.so`.

The confirmed target is a unit-run Docker server with SFTP access. The sidecar
runs as a second container beside the Arma container.

## Options

| Option | Server work | Log needed | Manual conversion | Effort | Decision |
| --- | --- | --- | --- | --- | --- |
| 1. Log watcher sidecar | Sidecar watches the shared log and converts | Yes | No | Low | First implementation |
| 2. Native capture plus sidecar | Extension writes a capture file, the sidecar converts it | No | No | Medium | Target design |
| 3. Native exporter | Extension writes the final PBO | No | No | High | Out of scope |
| 4. Server-only capture | Server records without client rows | No | Still needed | Medium | Rejected |

**Option 1 is chosen for the first implementation.** It needs no new extension,
so a unit can adopt it with the recorder it already runs. The cost is the log
dependency: logging must stay enabled, the log grows, and it must be visible to
the sidecar.

**Option 2 is the target design.** The recorder already has a native backend
hook at `BAR_logBackend=native` which calls `bellum_logger85`. Extend that
contract to write a capture file to a configurable directory outside the game
install. The sidecar then watches that directory instead of the log, and the log
dependency disappears. The capture directory, the sidecar container and the
`exports/` volume are the same in both options, so option 1 is not throwaway
work: only the input to the sidecar changes.

**Option 3 is out of scope.** It means porting the exporter, the animation bake
and the PBO packer into the extension. That is a large project with a large
risk, and the extension source does not exist in this repository.

**Option 4 is rejected.** It loses owner-local detail, which is what makes the
replay worth watching.

## Decision

Build option 1 now, as `producer/sidecar/watch.cjs` plus a container image.

- The sidecar watches one shared log file (`--log`) or a directory of logs
  (`--input`). It never uses the Docker socket and never reads the game install
  for writing.
- It converts with the existing `drewski-replay` tool. No converter logic is
  duplicated, and no native extension is added.
- The animation file is mounted read-only from the client installation at
  `/game/Addons/anims_f_data.pbo`. It is not baked into the image.
- The PBO and its `.pbo.json` receipt are published into `exports/` with the
  same no-overwrite contract as `scripts/mission-files.cjs`: hard link and
  unlink on one filesystem, exclusive copy otherwise.
- A state file records the log offset and every published PBO hash, so a
  restart, a second run or a rotated log cannot publish the same replay twice.
- SFTP reaches the host `exports/` folder. The download path is documented.

## Runtime contract

Three host behaviours shape the container setup. All three are checked in the
compose example and the sidecar defaults.

- **The capture file needs a converter extension.** The sidecar hands its input
  to `drewski-replay convert`, which accepts `.rpt`, `.rpt.gz`, `.aar.gz`, `.brl`
  and prepared `.pbo` files. Any other name exits 3 with
  `Choose a .rpt, .rpt.gz, .aar.gz, .brl or prepared .pbo file.` The shared file
  is therefore `/logs/server.rpt`.
- **The recorder writes to the error stream.** This server build writes the
  `diag_log` rows to the error stream and its banner to the output stream.
  Redirecting only one stream captures half the session. The Arma container
  merges both into the shared file and keeps the server process id, so SIGTERM
  reaches Arma:
  `sh -c 'exec ./arma3server_x64 ... > /logs/server.rpt 2>&1'`.
  A pipeline through `tee` also merges the streams, but the shell stays as the
  container process and a stop signal never reaches the server.
- **`-mpmissions` takes a server-relative path.** An absolute path is rejected
  with `[-mpmissions=] Path must be relative to Arma3 directory!`. The compose
  example copies the mission beside the server binary and passes a relative
  path.

## Affected files

| File | Change |
| --- | --- |
| `producer/sidecar/watch.cjs` | New: the watcher, conversion and publish loop |
| `producer/sidecar/Dockerfile` | New: Node 22 slim image with the producer tree and the published CLI |
| `producer/sidecar/Dockerfile.dockerignore` | New: keeps the build context small |
| `producer/sidecar/docker-compose.example.yml` | New: Arma container writing a shared log, sidecar reading it |
| `producer/sidecar/README.md` | New: setup, mounts, state file, limitations |
| `producer/sidecar/tests/watch.cjs` | New: complete log, second run, partial log, duplicate publish |
| `docs/Server-admin-guide.md` | New Docker and SFTP section |

`recorder/payload/bellum/server.sqf`, `wire.sqf` and `native-log.sqf` are the
option 2 touch points. They are not changed by this record.

## Test plan

- Unit: `node producer/sidecar/tests/watch.cjs` covers a complete log, a second
  run that skips, a partial log that produces no PBO, and the duplicate publish
  guard.
- Container: `docker build` then `docker run --once` against the task 17 server
  log produces exactly one PBO in the mounted `exports/` folder.
- Headless server: a recorded round with the sidecar running, a restart of the
  sidecar mid-run, one PBO, and no duplicate after the restart.
- Verification: `install-replay` (which runs `validateReplay`) and a structural
  `openPbo` check on the produced PBO.

## Licence position

- No code from `bellum_logger85` is used, ported or vendored. Option 2 stays
  blocked until its source and licence are known.
- The image contains this repository's code and the published `drewski-replay`
  binary only.
- The Arma 3 client animation file is never copied, committed or baked into an
  image. It is mounted read-only at run time from an installation the operator
  already owns. The image documents the mount and fails with a clear message
  when it is absent.
- The third-party notices in `docs/Third-party notices.md` are unchanged,
  because no new third-party component is added.

## Consequences and open questions

- **Server install animation file.** Answered: the dedicated server package does
  contain `addons/anims_f_data.pbo`, but it is a different BMTR variant and it
  cannot feed the bake. The sidecar therefore requires a client installation, or
  at least the client file, mounted read-only.
- **Capture file format and lifetime** (option 2). Not fixed here. The sidecar
  reads an append-only text stream with the same `BAR1|` rows, so a native
  capture can reuse the converter if it writes those rows.
- **Native extension trust.** Running code outside the mission sandbox is a host
  decision. Option 1 avoids it entirely, which is why it goes first.
- **Host capability.** A panel-only host cannot run the sidecar. For those hosts
  the documented path stays: download the log, convert on a PC with a client
  installation. The documentation states the limitation.
- **Retrieval path.** SFTP to the host `exports/` folder is the supported path.
  An HTTP or S3 upload is not part of this change.
- **Hosted converter.** Not in scope. It needs a privacy and cost decision from
  the maintainer, and it would be a separate service.
- **Log dependency (option 1).** A host that starts the server with `-noLogs`,
  or hides the log from the sidecar, gets no export. The sidecar logs `failed`
  and names the missing log, and the documentation says so.
- **Where this lives.** In this repository, under `producer/sidecar`, because it
  consumes the same converter and ships with the same release.

## Done-when status

| Issue criterion | Status |
| --- | --- |
| A native round produces a capture file and no log dependency | Not met by option 1; that is option 2 |
| The capture file lands in a configurable export directory | Partly: the sidecar's input path is configurable, the log path is the host's choice |
| A sidecar converts that file to a replay PBO in a mounted `exports/` folder | Met |
| An admin without an Arma PC can use a hosted converter or a sidecar | Met for a host that allows a second container; panel-only hosts have a stated limitation |
| The admin can download and play the PBO without a Windows PC | Met: SFTP the PBO from `exports/` and play it in Arma 3 on any platform |
| The log fallback still works | Met: the existing converter path is unchanged |
| Linux and Windows are covered | Linux only at first. The tool runs on Windows; the container is Linux |
