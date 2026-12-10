#!/usr/bin/env bash
# ofm-chat.sh — interactive OpenCode-style CLI for the local OFM gateway.
#
# Features:
#   • Picks a model from the live /v1/models list on first launch
#   • Auto-fetches the forwardKey (local ./data/settings.json, then the container)
#   • Streaming answers, multi-turn history, slash commands
#   • One-shot mode: ./ofm-chat.sh "explain linked lists in C"
#
# Usage:
#   ./scripts/ofm-chat.sh                 # interactive REPL
#   ./scripts/ofm-chat.sh "your question" # single turn, then exit
set -euo pipefail

PORT="${OFM_PORT:-18900}"
BASE="http://localhost:${PORT}/v1"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
HIST_FILE="$ROOT/.ofm-chat-history.jsonl"
MODEL=""

# ---------- colors (disabled when not a TTY) ----------
if [[ -t 1 ]]; then
  C_B=$'\033[1m'; C_C=$'\033[36m'; C_G=$'\033[32m'
  C_Y=$'\033[33m'; C_R=$'\033[31m'; C_D=$'\033[90m'; C_N=$'\033[0m'
else
  C_B=""; C_C=""; C_G=""; C_Y=""; C_R=""; C_D=""; C_N=""
fi

die() { printf "${C_R}[error]${C_N} %s\n" "$*" >&2; exit 1; }

# ---------- API key: local bind mount first, then the container ----------
fetch_key() {
  local key=""
  if [[ -r "$ROOT/data/settings.json" ]]; then
    key="$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1])).get("forwardKey",""))' \
      "$ROOT/data/settings.json" 2>/dev/null || true)"
  fi
  if [[ -z "$key" ]] && command -v docker >/dev/null 2>&1; then
    key="$(docker compose -f "$ROOT/docker-compose.yml" exec -T ofm node -e '
      const fs=require("fs");
      try{const s=JSON.parse(fs.readFileSync("/data/settings.json","utf8"));
          process.stdout.write(s.forwardKey||"");}catch(e){}' 2>/dev/null || true)"
  fi
  [[ -n "$key" ]] || die "no forwardKey found. Is the container up? (docker compose ps)"
  printf '%s' "$key"
}

mask_key() { local k=$1; echo "${k:0:8}…${k: -4}"; }

# ---------- model list / picker ----------
fetch_models() {
  python3 - "$BASE" "$KEY" <<'PY'
import json, sys, urllib.request
base, key = sys.argv[1], sys.argv[2]
req = urllib.request.Request(base + "/models",
                             headers={"Authorization": "Bearer " + key})
try:
    data = json.load(urllib.request.urlopen(req, timeout=20))
except Exception as e:
    print("__ERROR__:" + str(e), file=sys.stderr); sys.exit(1)
ids = [m.get("id", "") for m in data.get("data", []) if m.get("id")]
for i, mid in enumerate(ids, 1):
    print(f"{i:2}) {mid}")
print("__IDS__ " + " ".join(ids))
PY
}

pick_model() {
  echo
  printf "${C_C}Available models on %s${C_N}\n" "$BASE"
  local out ids=()
  out="$(fetch_models)" || die "could not list models — check the container and key"
  while IFS= read -r line; do
    [[ "$line" == __IDS__\ * ]] && read -ra ids <<< "${line#__IDS__ }" || printf '  %s\n' "$line"
  done <<< "$out"
  [[ ${#ids[@]} -gt 0 ]] || die "model list empty"

  local choice
  printf "${C_B}Pick a model number (default 1): ${C_N}"
  read -r choice || true
  if [[ -z "$choice" ]]; then choice=1; fi
  if [[ "$choice" =~ ^[0-9]+$ ]] && (( choice >= 1 && choice <= ${#ids[@]} )); then
    MODEL="${ids[$((choice-1))]}"
  else
    local hit
    hit="$(printf '%s\n' "${ids[@]}" | grep -Fx "$choice" || true)"
    [[ -n "$hit" ]] && MODEL="$choice" || die "invalid selection: $choice"
  fi
  printf "${C_G}✔ model: ${C_B}%s${C_N}\n" "$MODEL"
}

# ---------- one turn: stream answer, persist history ----------
chat_turn() {
  local user_msg=$1
  python3 - "$KEY" "$BASE" "$MODEL" "$HIST_FILE" "$user_msg" <<'PY'
import json, sys, urllib.request, urllib.error

key, base, model, hist_file, message = sys.argv[1:6]
history = []
try:
    with open(hist_file, encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if line:
                history.append(json.loads(line))
except FileNotFoundError:
    pass
history.append({"role": "user", "content": message})

def call(stream):
    payload = {"model": model, "messages": history, "stream": stream,
               "temperature": 0.7}
    req = urllib.request.Request(
        base + "/chat/completions",
        data=json.dumps(payload).encode(),
        headers={"Authorization": "Bearer " + key,
                 "Content-Type": "application/json"})
    return urllib.request.urlopen(req, timeout=180)

content = ""
try:
    resp = call(True)
    for raw in resp:
        line = raw.decode(errors="ignore").strip()
        if not line.startswith("data:"):
            continue
        data = line[5:].strip()
        if data == "[DONE]":
            break
        try:
            obj = json.loads(data)
        except json.JSONDecodeError:
            continue
        choices = obj.get("choices") or []
        if not choices:
            continue
        if "delta" in choices[0]:
            chunk = choices[0]["delta"].get("content") or ""
        else:
            chunk = choices[0].get("message", {}).get("content") or ""
        if chunk:
            content += chunk
            print(chunk, end="", flush=True)
    print()
except urllib.error.HTTPError as e:
    # Retry non-streaming if the upstream rejected SSE for this model.
    try:
        resp = call(False)
        obj = json.loads(resp.read().decode())
        content = obj["choices"][0]["message"].get("content", "")
        print(content)
    except Exception:
        print(f"[http {e.code}] {e.read().decode()[:600]}")
        sys.exit(1)
except Exception as err:
    print(f"[network] {err}")
    sys.exit(1)
if content.strip():
    with open(hist_file, "a", encoding="utf-8") as f:
        f.write(json.dumps({"role": "user", "content": message}, ensure_ascii=False) + "\n")
        f.write(json.dumps({"role": "assistant", "content": content}, ensure_ascii=False) + "\n")
PY
}

# ---------- help ----------
show_help() {
  cat <<EOF
${C_B}Commands${C_N}
  /models        list available models
  /model         reopen the model picker
  /clear         erase conversation history
  /key           show the active API key (masked)
  /help          this help
  /quit          exit
${C_D}One-shot: ./scripts/ofm-chat.sh "your question"${C_N}
EOF
}

# ---------- boot ----------
KEY="$(fetch_key)"
[[ -t 0 ]] || { # non-interactive: one-shot mode
  [[ $# -gt 0 ]] || die "provide a message in one-shot mode"
  MODEL="${OFM_MODEL:-}"
  if [[ -z "$MODEL" ]]; then
    first_id="$(fetch_models 2>/dev/null | grep '^__IDS__' | cut -d' ' -f2 || true)"
    MODEL="${first_id:-deepseek-v4.1-flash-free}"
  fi
  printf "${C_D}● %s${C_N}\n" "$MODEL"
  chat_turn "$*"
  exit 0
}

clear 2>/dev/null || true
cat <<EOF
${C_B}╭─ OFM Chat ────────────────────────────────╮
│  endpoint : ${C_C}${BASE}${C_N}
│  key      : ${C_D}$(mask_key "$KEY")${C_N}
│  history  : ${C_D}${HIST_FILE}${C_N}
╰───────────────────────────────────────────${C_N}
EOF
show_help
pick_model

while IFS= read -r -p "${C_C}› ${C_N}" line; do
  case "$line" in
    /quit|/exit) printf "${C_D}bye 👋${C_N}\n"; break ;;
    /help) show_help ;;
    /models) fetch_models ;;
    /model) pick_model ;;
    /clear) : > "$HIST_FILE"; printf "${C_G}history cleared${C_N}\n" ;;
    /key)   printf "%s\n" "$(mask_key "$KEY")" ;;
    "")     continue ;;
    *)
      [[ -z "$MODEL" ]] && pick_model
      printf "${C_D}● %s${C_N}\n" "$MODEL"
      chat_turn "$line"
      ;;
  esac
done
