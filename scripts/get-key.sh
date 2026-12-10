#!/usr/bin/env bash
# Print the persisted API keys from the running container.
#   forwardKey       -> local API on http://localhost:18900/v1 (Bearer token)
#   standaloneLanKey -> LAN relay on http://<host>:18901/v1 (Bearer token)
#
# Usage:  ./scripts/get-key.sh
set -euo pipefail

COMPOSE_FILE="${COMPOSE_FILE:-docker-compose.yml}"

docker compose -f "$COMPOSE_FILE" exec -T ofm node -e '
const fs = require("fs");
const path = "/data/settings.json";
if (!fs.existsSync(path)) { console.error("settings.json not found yet — wait for first boot."); process.exit(1); }
const s = JSON.parse(fs.readFileSync(path, "utf8"));
console.log("local API (management + /v1)  :", s.forwardKey || "(not generated yet)");
console.log("LAN relay (/v1, port 18901)   :", s.standaloneLanKey || "(disabled or not generated yet)");
'
