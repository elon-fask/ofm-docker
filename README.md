# Our Free Model — Docker (standalone server)

Docker setup for **[Ebony-Vinyl/dsh-our-free-model](https://github.com/Ebony-Vinyl/dsh-our-free-model)**
(v`2.9.2`, MIT). It runs the project's official **standalone local server**
(`node packages/standalone/cli.mjs`, a.k.a. `npm run start:standalone`) in a
container and exposes:

- a web **management UI** with the model picker, settings, usage dashboard;
- an **OpenAI-compatible API** at `/v1` (`/v1/models`, `/v1/chat/completions`, `/v1/responses`);
- a free model lane (anonymous OpenCode gateway + Kilo free pool) that needs
  **no login, no account, no API key**;
- optional **LAN relay** so other machines can call the models over the network.

This package is built for workstations where `/home/$USER` is full (e.g. 42
sessions): **project files, app data, Docker CLI state, build cache and image
storage all live under `/goinfre/$USER`**.

## Plugin mode vs standalone mode — read this first

The upstream repository is a **plugin for dsh (DeepSeek Harness)**, which is an
Electron desktop app / desktop CLI host. The plugin (`dsh plugin add …`)
cannot run inside Docker on its own: it needs the dsh host process and its
GUI plugin manager.

What *can* be containerized officially is the **standalone server** shipped in
the same repository: it bundles the same free lanes, account channels,
aggregate providers and the local gateway, and does not read any plugin data.
This project packages that mode. If you specifically need the dsh desktop app,
install the Windows/macOS release from the upstream [Releases page](https://github.com/Ebony-Vinyl/dsh-our-free-model/releases/latest)
on a desktop machine instead.

## Requirements

- Docker Engine + Compose plugin (`docker compose version`)
- A writable `/goinfre/$USER` directory
- Outbound network access (the free lanes call upstream model gateways)

## Run everything from /goinfre (home partition full)

Typical symptom:

```
mkdir /home/$USER/.docker/buildx: no space left on device
```

Everything heavy moves to `/goinfre/$USER`:

| What | Location on goinfre |
|------|----------------------|
| Project files | `/goinfre/$USER/ofm-docker` |
| App data (keys, stats) | `/goinfre/$USER/ofm-docker/data` (bind mount `./data:/data`) |
| Docker CLI config + buildx metadata | `/goinfre/$USER/.docker` (`DOCKER_CONFIG`) |
| Images, containers, volumes, build cache | `/goinfre/$USER/docker-data` (daemon `data-root`) |

### Steps

```bash
# 1. Put the project on goinfre (do not keep it under /home)
mkdir -p /goinfre/$USER
unzip ofm-docker.zip -d /goinfre/$USER/
cd /goinfre/$USER/ofm-docker

# 2. One-time setup: redirect Docker state to goinfre
./scripts/setup-docker-goinfre.sh

# 3. Load the exports in this shell (rc files are also patched for future shells)
export DOCKER_CONFIG=/goinfre/$USER/.docker

# 4. Build and start
docker compose up -d --build
docker compose logs -f ofm        # one-time management link (10 min)
```

### No sudo on the machine?

`setup-docker-goinfre.sh` changes the system daemon `data-root` only when
passwordless sudo works. Otherwise run the personal rootless daemon:

```bash
./scripts/start-rootless-docker.sh        # keep this terminal open
# in another terminal:
export DOCKER_HOST=unix:///goinfre/$USER/docker.sock
export DOCKER_CONFIG=/goinfre/$USER/.docker
cd /goinfre/$USER/ofm-docker && docker compose up -d --build
```

### Verify nothing is writing to /home anymore

```bash
docker info | grep "Docker Root Dir"      # expect /goinfre/$USER/docker-data
docker system df                          # images / build cache on goinfre
df -h /goinfre/$USER /home/$USER
```

## Keys and first login

```bash
./scripts/get-key.sh
# local API  : forwardKey       -> http://localhost:18900/v1  (Bearer)
# LAN relay  : standaloneLanKey -> http://<host-LAN-IP>:18901/v1 (Bearer)
```

### Which URL do I open?

| URL | Where | What it serves |
|-----|-------|----------------|
| `http://localhost:18900/#login=...` | your browser | ✅ Management UI **and** local API (uses `forwardKey`) |
| `http://<host-LAN-IP>:18901/v1` | other devices / API clients | LAN relay: **inference API only** (`standaloneLanKey`); no web UI — opening it in a browser returns a JSON key error, that is expected |
| `http://127.0.0.1:19000/...` | inside the container only | Never reachable from your browser/host; do not use it outside the container |

The management link printed in `docker compose logs` expires after 10 minutes.
It shows the internal address `http://127.0.0.1:19000/#login=...`; open it as
**`http://localhost:18900/#login=...`** instead (same `#login=...` fragment,
host port through socat). A link from a previous run (different `#login=` value)
is invalid once expired. If the link expires, open `http://localhost:18900/`
and log in with the `forwardKey` printed by `./scripts/get-key.sh`.

### Call the API

Pick a model id from `./scripts/test-api.sh` output (ids end in `-free`,
e.g. `deepseek-v4.1-flash-free`):

```bash
KEY="$(docker compose exec -T ofm node -e '
const s=JSON.parse(require("fs").readFileSync("/data/settings.json","utf8"));
process.stdout.write(s.forwardKey)')"

curl http://localhost:18900/v1/models -H "Authorization: Bearer $KEY"

curl http://localhost:18900/v1/chat/completions \
  -H "Authorization: Bearer $KEY" \
  -H "Content-Type: application/json" \
  -d '{
    "model": "deepseek-v4.1-flash-free",
    "messages": [{"role": "user", "content": "Say hello in one sentence."}]
  }'
```

`./scripts/test-api.sh` runs the model-list smoke test automatically.

### Interactive chat CLI (OpenCode style)

`./scripts/ofm-chat.sh` is a terminal client: it auto-loads the `forwardKey`,
shows the live model list, lets you pick one, then keeps a multi-turn history
with streaming answers.

```bash
./scripts/ofm-chat.sh                    # interactive REPL
./scripts/ofm-chat.sh "explain linked lists in C"   # one-shot turn
```

REPL commands:

| Command | Action |
|---|---|
| `/models` | list available models |
| `/model` | reopen the model picker |
| `/clear` | erase conversation history |
| `/key` | show the masked active key |
| `/help` | command list |
| `/quit` | exit |

History persists in `.ofm-chat-history.jsonl` next to the compose file; set
`OFM_MODEL=<id>` to skip the picker in one-shot mode.

**LAN relay note:** the log's `172.18.0.2` address is the Docker bridge IP of
the container. Other machines on your LAN must use the **host's** LAN IP
(`hostname -I` on the host), e.g. `http://192.168.x.x:18901/v1`, with the
`standaloneLanKey`.

## Ports

| Port | Binding inside container | Purpose |
|------|--------------------------|---------|
| `18900` | `0.0.0.0` = `socat` forwarder, then `127.0.0.1:19000` = node | Management UI + local OpenAI-compatible API (`forwardKey`) |
| `19000` | `127.0.0.1` (internal, never published) | Node service itself; socat proxies `18900` → `19000` |
| `18901` | `0.0.0.0` (LAN relay, when `ENABLE_LAN=1`) | Inference-only API on the LAN (`standaloneLanKey`); management UI is never exposed here |

The main service **binds loopback by design** (the upstream code refuses any
non-loopback host). Node listens on internal `19000`; `socat` publishes it on
`18900`. The two must stay on different ports — otherwise `socat` holding
`0.0.0.0:18900` makes node's loopback bind fail with `EADDRINUSE` and node
silently falls back to another port.

## Configuration (environment variables)

| Variable | Default | Meaning |
|----------|---------|---------|
| `OFM_REF` | `v2.9.2` | Upstream git tag built into the image (build-time arg) |
| `OFM_PORT` | `18900` | Published port: `socat` listens here and Docker maps it |
| `OFM_INTERNAL_PORT` | `19000` | Node loopback listener inside the container; keep different from `OFM_PORT` |
| `ENABLE_SOCAT` | `1` | Republish the loopback service on `0.0.0.0` for Docker ports |
| `ENABLE_LAN` | `1` | Enable the `0.0.0.0` inference relay |
| `LAN_PORT` | `18901` | LAN relay port |
| `NO_REFRESH` | `0` | `1` skips startup/periodic model-list refresh; manual refresh still works |
| `DOCKER_CONFIG` | — | Set by `setup-docker-goinfre.sh` to `/goinfre/$USER/.docker` |
| `DOCKER_HOST` | — | Rootless fallback socket: `unix:///goinfre/$USER/docker.sock` |

A `.env` file at the project root overrides Compose variables (see `.env.example`).

### Troubleshooting EADDRINUSE / hanging API calls

- **Logs show `bind: port 18900 ... EADDRINUSE` and `listening on 18901 instead`:**
  fixed by the split internal/published ports above; rebuild with
  `docker compose up -d --build`.
- **Host port already occupied** (error like `bind: address already in use`):
  check with `ss -ltnp | grep -E ':18900|:18901'`, then change the published
  host port in `docker-compose.yml`, e.g. `38900:18900`.
- **`test-api.sh` hangs:** the service fell back to another port; check
  `docker compose logs ofm`, rebuild, and re-run `./scripts/get-key.sh`.

### Container keeps restarting (`Restarting (N)`)

Typical log: `启动失败：数据目录已有服务运行 ... service.lock` (EEXIST) —
a stale lock file or a leftover node process holding the lock socket.

1. Fast recovery (does everything below in one shot):

   ```bash
   ./scripts/reset.sh
   ```

2. Manual equivalent — fix permissions **inside the container**, because files
   were created by the container uid and host-side `chmod ./data` fails with
   `Operation not permitted` (those errors are expected and harmless):

   ```bash
   docker compose down
   docker compose run --rm --user root --entrypoint sh ofm -c \
     'chmod -R u+rwX /data 2>/dev/null || true; chmod 777 /data; rm -f /data/service.lock'
   docker compose up -d --build     # --build IS required after replacing files
   ```

   > Plain `docker compose up -d` reuses the old image; entrypoint changes only
   > apply after `--build`. If logs lack the `[entrypoint] node exited with code`
   > line, you are still running the old image.

3. Port conflict instead of a lock error: check the host with
   `ss -ltnp | grep -E ':18900|:18901'`, then remap the left side of the
   `ports:` entries in `docker-compose.yml` (e.g. `38900:18900`).

4. `docker compose ps` should show `Up (healthy)` after ~25 s;
   `docker compose logs -f ofm` then prints the one-time management link.

## Data persistence

App state lives in the bind mount `./data` (`/data` in the container):
`settings.json` (API keys, channel tokens), usage stats, service lock and
cached model lists. Because it is a bind mount next to the project on
goinfre, keys survive container rebuilds and image prunes.

```bash
docker compose logs -f ofm     # follow logs
docker compose restart ofm     # restart
docker compose down            # stop, keep data in ./data
rm -rf ./data                  # wipe keys/stats manually
```

## Upgrade

```bash
cd /goinfre/$USER/ofm-docker
OFM_REF=v2.9.3 docker compose up -d --build
```

Check the upstream [Releases](https://github.com/Ebony-Vinyl/dsh-our-free-model/releases)
page for the latest stable tag (tags ending in `-macos-unofficial` are community
desktop builds, not server releases). Old images can be pruned afterwards:

```bash
docker image prune -f
```

## Security and limitations (from upstream docs)

- **Free ≠ unlimited or private.** The anonymous lanes are rate-limited and
  return HTTP 429 under heavy use; the Kilo free pool states prompts may be
  logged upstream for service improvement. **Do not send passwords, keys,
  personal data or commercial secrets through the free lanes** — use your own
  paid provider key in the aggregate channels for sensitive work.
- The local API requires a Bearer key; unauthenticated requests are rejected.
  The LAN relay uses a separate key and only allows the inference paths.
- The management UI itself stays loopback-only; the LAN relay serves inference
  only, never the management endpoints.
- Models come from third-party upstream gateways the author does not control;
  availability and model names can change without notice.
- **goinfre is scratch space, not a backup:** it can be cleared between
  sessions; keys/settings in `./data` should be exported from the management
  UI if you need them back. Images and build cache are rebuildable.
- Upstream license: MIT for the plugin code; bundled third-party components
  keep their own terms.

## Layout

```
ofm-docker/
├── Dockerfile              # node:22-slim + pinned upstream release tarball
├── docker-compose.yml      # service, ports, bind mount ./data, healthcheck
├── .env.example            # optional overrides
├── .dockerignore
├── README.md
└── scripts/
    ├── setup-docker-goinfre.sh   # redirect CLI/buildx/daemon state to goinfre
    ├── start-rootless-docker.sh  # no-sudo daemon on goinfre
    ├── entrypoint.sh             # node CLI + optional socat forwarder
    ├── reset.sh                  # recovery from a restart loop / stale lock
    ├── get-key.sh                # prints forwardKey / standaloneLanKey
    ├── ofm-chat.sh               # interactive OpenCode-style chat CLI
    └── test-api.sh               # GET /v1/models smoke test
```
