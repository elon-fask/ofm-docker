#!/usr/bin/env bash
# Full recovery from a restart loop / stale lock / permission errors:
#   stop -> fix /data permissions inside the container (root) -> clear lock
#   -> rebuild -> start
# Usage: ./scripts/reset.sh
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

echo "[reset] stopping containers..."
docker compose down

mkdir -p ./data

echo "[reset] fixing /data ownership/permissions inside the container (root)..."
# Host-side `chmod` fails when files were created by the container uid;
# doing it inside the container works for both rootful and rootless Docker.
docker compose run --rm --user root --entrypoint sh ofm -c '
  chmod -R u+rwX /data 2>/dev/null || true
  chmod 777 /data
  rm -f /data/service.lock
  echo "[reset] lock removed, /data writable"
'

echo "[reset] rebuilding image (picks up entrypoint changes) and starting..."
docker compose up -d --build

sleep 6
echo
docker compose ps
echo
echo "[reset] last log lines:"
docker compose logs --tail=30 ofm
