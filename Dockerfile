# Our Free Model (dsh-our-free-model) — standalone server image
# Official source: https://github.com/Ebony-Vinyl/dsh-our-free-model
#
# This image runs the project's *standalone local server*
# (`npm run start:standalone` / `node packages/standalone/cli.mjs`).
# The standalone mode needs no dsh host, no login and no API key for the
# free lanes, and exposes an OpenAI-compatible gateway on /v1.

FROM node:22-bookworm-slim

# Pin the upstream release tag. Override at build time:
#   docker compose build --build-arg OFM_REF=v2.9.2
ARG OFM_REF=v2.9.2
ENV OFM_HOME=/data \
    NODE_ENV=production \
    OFM_REF=${OFM_REF}

# socat: userland TCP forwarder. The main service binds loopback (127.0.0.1)
# only by design; socat publishes it on 0.0.0.0 so Docker port publishing
# works in bridge networks.
# Note: the official node image already defines the non-root user `node`
# (UID 1000) — reuse it; do NOT create another UID 1000 account.
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl socat \
 && rm -rf /var/lib/apt/lists/*

WORKDIR /app

# Download the pinned release tarball (source-only, no .git history)
RUN curl -fsSL "https://github.com/Ebony-Vinyl/dsh-our-free-model/archive/refs/tags/${OFM_REF}.tar.gz" -o /tmp/ofm.tar.gz \
 && tar -xzf /tmp/ofm.tar.gz --strip-components=1 -C /app \
 && rm -f /tmp/ofm.tar.gz \
 && mkdir -p /data \
 && chown -R node:node /app /data

# The standalone server has zero runtime npm dependencies:
# the prebuilt UI lives in packages/standalone/web/ and the core is plain JS.
# No `npm ci` is required to run it.

COPY --chown=node:node scripts/entrypoint.sh /app/scripts/entrypoint.sh
RUN chmod +x /app/scripts/entrypoint.sh

USER node
VOLUME ["/data"]
EXPOSE 18900 18901

ENTRYPOINT ["/app/scripts/entrypoint.sh"]
