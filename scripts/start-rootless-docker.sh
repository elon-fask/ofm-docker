#!/usr/bin/env bash
# No-sudo fallback: run a personal dockerd whose data-root lives on /goinfre.
#
# Use this when setup-docker-goinfre.sh could not change the system daemon
# (no sudo). It starts the daemon in the foreground; keep it running in a
# second terminal or with nohup.
#
# Usage:
#   ./scripts/start-rootless-docker.sh
# Then in your working shell:
#   export DOCKER_HOST=unix:///goinfre/$USER/docker.sock
#   export DOCKER_CONFIG=/goinfre/$USER/.docker
#   docker compose up -d --build
set -euo pipefail

GOINFRE="/goinfre/$USER"
export DOCKER_CONFIG="$GOINFRE/.docker"
SOCK="$GOINFRE/docker.sock"
DATA_ROOT="$GOINFRE/docker-data"

mkdir -p "$DATA_ROOT" "$DOCKER_CONFIG"

if command -v dockerd-rootless.sh >/dev/null 2>&1; then
  echo "[INFO] rootless dockerd: data-root=$DATA_ROOT  sock=$SOCK"
  exec dockerd-rootless.sh \
    --data-root="$DATA_ROOT" \
    --host="unix://$SOCK"
elif command -v dockerd >/dev/null 2>&1; then
  echo "[INFO] dockerd: data-root=$DATA_ROOT  sock=$SOCK (no iptables/bridge)"
  exec dockerd \
    --data-root="$DATA_ROOT" \
    --host="unix://$SOCK" \
    --iptables=false \
    --bridge=none
else
  echo "[FAIL] neither dockerd-rootless.sh nor dockerd found on PATH" >&2
  exit 1
fi
