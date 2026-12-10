# The sidecar image carries this repository's code and the published CLI only.
# The Arma client animation file is mounted at run time, never copied in: it is
# a client asset, it is large, and the dedicated server variant cannot feed the
# bake.
# Pinned: the replay pages are deflate-compressed with the zlib that Node links,
# so the PBO hash is comparable only inside one image. This tag is the canonical
# conversion environment; it is the one the sidecar tests and the round trip ran
# on (Node 22.23.5, zlib 1.4-02826db).
FROM node:22.23.5-bookworm-slim

# The tool keeps the default globalisation mode, so it needs ICU at run time.
# Without it the first date or culture access aborts the process.
RUN apt-get update \
 && apt-get install -y --no-install-recommends libicu72 \
 && rm -rf /var/lib/apt/lists/*

WORKDIR /opt/drewski
COPY producer /opt/drewski/producer

RUN chmod +x /opt/drewski/producer/cli/bin/linux-x64/drewski-replay \
 && mkdir -p /game/Addons /logs /exports /state

# The sidecar writes the exports and the state file, so it runs as root unless
# the operator passes --user. Mount a client animation file at /game/Addons.
VOLUME ["/logs", "/exports", "/state"]
ENV LOG=/logs/server.rpt EXPORTS=/exports GAME=/game STATE=/state/state.json LANG=C.UTF-8

ENTRYPOINT ["node", "/opt/drewski/producer/sidecar/watch.cjs"]
CMD ["--log", "/logs/server.rpt", "--exports", "/exports", "--game", "/game", "--state", "/state/state.json"]
