#!/usr/bin/env bash
# Move Docker state off the full home partition and onto /goinfre/$USER:
#   1. CLI config + buildx metadata  -> $GOINFRE/.docker   (DOCKER_CONFIG)
#   2. daemon data-root (images, containers, volumes, build cache)
#                                    -> $GOINFRE/docker-data
#   3. project data dir (bind mount) -> ./data next to this project
#
# Run once from the project root:
#   ./scripts/setup-docker-goinfre.sh
# Then:
#   export DOCKER_CONFIG=/goinfre/$USER/.docker
#   docker compose up -d --build
set -euo pipefail

GOINFRE="/goinfre/$USER"
DOCKER_CFG="$GOINFRE/.docker"
BUILDX_STATE="$DOCKER_CFG/buildx-state"
DAEMON_ROOT="$GOINFRE/docker-data"
PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

ok()   { printf '\033[32m[ OK ]\033[0m %s\n' "$*"; }
info() { printf '\033[36m[INFO]\033[0m %s\n' "$*"; }
warn() { printf '\033[33m[WARN]\033[0m %s\n' "$*"; }
die()  { printf '\033[31m[FAIL]\033[0m %s\n' "$*" >&2; exit 1; }

[[ -d /goinfre ]] || die "/goinfre does not exist on this machine"
[[ -w "$GOINFRE" ]] || die "$GOINFRE is not writable"

mkdir -p "$DOCKER_CFG" "$BUILDX_STATE" "$DAEMON_ROOT" "$PROJECT_DIR/data"
chmod 777 "$PROJECT_DIR/data" 2>/dev/null || true

# 1) CLI config + buildx metadata (~/.docker -> goinfre)
if [[ -d "$HOME/.docker" && ! -e "$DOCKER_CFG/config.json" ]]; then
  cp -a "$HOME/.docker/." "$DOCKER_CFG/" 2>/dev/null || true
  ok "copied existing ~/.docker config to $DOCKER_CFG"
fi
chmod -R u+rwX "$DOCKER_CFG" 2>/dev/null || true
ok "CLI config + buildx metadata -> $DOCKER_CFG"

# 2) Persist the exports in shell rc files (small export lines only)
for rc in "$HOME/.zshrc" "$HOME/.bashrc"; do
  [[ -f "$rc" ]] || continue
  if ! grep -q 'DOCKER_CONFIG=/goinfre' "$rc" 2>/dev/null; then
    {
      echo ""
      echo "# Docker CLI/buildx state moved to /goinfre (home partition full)"
      echo "export DOCKER_CONFIG=\"$DOCKER_CFG\""
      echo "export BUILDKIT_STATE_DIR=\"$BUILDX_STATE\""
    } >> "$rc"
    ok "added Docker exports to $rc"
  fi
done
export DOCKER_CONFIG="$DOCKER_CFG"
export BUILDKIT_STATE_DIR="$BUILDX_STATE"

# 3) Daemon data-root: images, containers, volumes, build cache
if sudo -n true 2>/dev/null; then
  sudo mkdir -p /etc/docker
  sudo python3 - "$DAEMON_ROOT" <<'PY'
import json, os, sys
p = "/etc/docker/daemon.json"
data = {}
if os.path.exists(p):
    try:
        with open(p) as f: data = json.load(f)
    except Exception:
        data = {}
data["data-root"] = sys.argv[1]
with open(p, "w") as f: json.dump(data, f, indent=2)
PY
  ok "data-root=$DAEMON_ROOT written to /etc/docker/daemon.json"
  if sudo systemctl restart docker 2>/dev/null; then
    ok "docker restarted (systemd)"
  elif sudo service docker restart 2>/dev/null; then
    ok "docker restarted (sysv)"
  else
    warn "restart docker manually: sudo systemctl restart docker"
  fi
else
  warn "no passwordless sudo: system daemon data-root not changed."
  warn "No-sudo fallback: run ./scripts/start-rootless-docker.sh, then:"
  warn "  export DOCKER_HOST=unix://$GOINFRE/docker.sock"
fi

# 4) Buildx builder metadata on goinfre (docker driver; cache lives in daemon data-root)
if command -v docker >/dev/null 2>&1; then
  docker buildx create --name goinfre-builder --use 2>/dev/null \
    || docker buildx use default 2>/dev/null \
    || true
  ok "buildx builder ready (metadata under $DOCKER_CFG/buildx)"
fi

cat <<EOF

Layout on this machine:
  project        : $PROJECT_DIR
  app data       : $PROJECT_DIR/data   (bind mount ./data:/data)
  CLI/buildx     : $DOCKER_CFG
  daemon data    : $DAEMON_ROOT        (images, containers, volumes, cache)

Next steps:
  export DOCKER_CONFIG=$DOCKER_CFG
  docker compose up -d --build

Verify:
  docker info | grep "Docker Root Dir"
  docker system df
EOF
