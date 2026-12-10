#!/usr/bin/env bash
# Smoke test: list models through the local OpenAI-compatible endpoint.
# Usage:  ./scripts/test-api.sh
set -euo pipefail

PORT="${OFM_PORT:-18900}"
KEY="$(docker compose exec -T ofm node -e '
const fs=require("fs");
const s=JSON.parse(fs.readFileSync("/data/settings.json","utf8"));
process.stdout.write(s.forwardKey||"");
')"

if [[ -z "$KEY" ]]; then
  echo "No forwardKey found in /data/settings.json — is the container running?" >&2
  exit 1
fi

echo "GET http://localhost:${PORT}/v1/models"
curl -fsS "http://localhost:${PORT}/v1/models" \
  -H "Authorization: Bearer ${KEY}" \
  | node -e 'let d="";process.stdin.on("data",c=>d+=c).on("end",()=>{const j=JSON.parse(d);console.log("models:",(j.data||[]).length);for(const m of (j.data||[]).slice(0,15))console.log(" -",m.id);})'
