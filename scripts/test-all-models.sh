#!/usr/bin/env bash
set -uo pipefail

# ⚙️ CONFIG
API_URL="http://localhost:18900/v1"
TEST_PROMPT="Give one short tip for staying productive while learning to code."
MAX_TOKENS=80 # shorter = faster test, adjust as needed

# Colors
B=$'\033[1m' G=$'\033[32m' Y=$'\033[33m' R=$'\033[31m' C=$'\033[36m' M=$'\033[35m' N=$'\033[0m'

ok() { printf "${G}[✓ PASS]${N} %s\n" "$*"; }
warn() { printf "${Y}[⚠ WARN]${N} %s\n" "$*"; }
fail() { printf "${R}[✗ FAIL]${N} %s\n" "$*"; }
info() { printf "${C}[i INFO]${N} %s\n" "$*"; }
speed() { printf "${M}⏱ %6.1fs${N} | %s\n" "$1" "$2"; }

# ─── Welcome ────────────────────────────────────────────────────────
echo ""
echo "${B}╔══════════════════════════════════════════════════════════════╗${N}"
echo "${B}║    OFM Model Speed & Availability Tester ⚡                  ║${N}"
echo "${B}╚══════════════════════════════════════════════════════════════╝${N}"
echo ""
info "API URL: $API_URL"

# ─── Auto-get API key ────────────────────────────────────────────────
info "Fetching API key from ./scripts/get-key.sh..."
KEY_OUTPUT=$(./scripts/get-key.sh 2>&1)
FORWARD_KEY=$(echo "$KEY_OUTPUT" | grep "^local API" | sed 's/.*: *//')

if [[ -z "$FORWARD_KEY" ]]; then
  fail "Could not extract key. Output was:"
  echo "$KEY_OUTPUT"
  echo ""
  read -s -p "Paste forwardKey manually: " FORWARD_KEY
fi
info "API Key ✓"
echo ""

# ─── Fetch model list ───────────────────────────────────────────────
info "Fetching model list..."
MODELS_JSON=$(curl -s -H "Authorization: Bearer $FORWARD_KEY" "$API_URL/models")

MODEL_IDS=$(python3 -c "
import sys, json
try:
    data = json.loads(sys.stdin.read())
    models = [m['id'] for m in data.get('data', data)]
    print('\n'.join(models))
except Exception as e:
    print('ERROR:' + str(e), file=sys.stderr)
" <<<"$MODELS_JSON")

if [[ "$MODEL_IDS" == ERROR:* ]] || [[ -z "$MODEL_IDS" ]]; then
  fail "Failed to get models. Check API_URL and key."
  exit 1
fi

TOTAL_MODELS=$(echo "$MODEL_IDS" | grep -c .)
info "Found $TOTAL_MODELS models — starting speed tests..."
echo ""

# ─── Arrays to store results ────────────────────────────────────────
declare -A RESULT_STATUS
declare -A RESULT_TIME
declare -A RESULT_SNIPPET

WORKING=0
QUOTA_LIMITED=0
REGION_BLOCKED=0
OTHER_ERROR=0

# ─── Test each model ────────────────────────────────────────────────
while IFS= read -r MODEL_ID; do
  [[ -z "$MODEL_ID" ]] && continue
  printf "%-52s" "Testing: $MODEL_ID ... "

  START_TIME=$(date +%s.%N)

  RESPONSE=$(curl -s -w "\n%{http_code}" -o - \
    -H "Authorization: Bearer $FORWARD_KEY" \
    -H "Content-Type: application/json" \
    -d '{
            "model": "'"$MODEL_ID"'",
            "messages": [{"role": "user", "content": "'"$TEST_PROMPT"'"}],
            "max_tokens": '$MAX_TOKENS',
            "temperature": 0.7
        }' "$API_URL/chat/completions" 2>/dev/null)

  END_TIME=$(date +%s.%N)
  ELAPSED=$(echo "$END_TIME - $START_TIME" | bc)

  HTTP_CODE=$(echo "$RESPONSE" | tail -n1)
  BODY=$(echo "$RESPONSE" | head -n -1)

  case "$HTTP_CODE" in
  200)
    ANSWER=$(python3 -c "
import sys, json
try:
    data = json.loads(sys.stdin.read())
    text = data['choices'][0]['message']['content'].strip()
    print(text[:50].replace('\n',' '))
except:
    print('')
" <<<"$BODY")
    if [[ -n "$ANSWER" ]]; then
      printf "${G}✓${N}  ⏱ %5.1fs  →  %s\n" "$ELAPSED" "$ANSWER"
      RESULT_STATUS["$MODEL_ID"]="OK"
      RESULT_TIME["$MODEL_ID"]="$ELAPSED"
      RESULT_SNIPPET["$MODEL_ID"]="$ANSWER"
      WORKING=$((WORKING + 1))
    else
      printf "${Y}⚠${N}  ⏱ %5.1fs     (empty response)\n" "$ELAPSED"
      RESULT_STATUS["$MODEL_ID"]="EMPTY"
      RESULT_TIME["$MODEL_ID"]="$ELAPSED"
      OTHER_ERROR=$((OTHER_ERROR + 1))
    fi
    ;;
  429)
    printf "${Y}⏳${N}  ⏱ %5.1fs     RATE LIMIT / COOLDOWN\n" "$ELAPSED"
    RESULT_STATUS["$MODEL_ID"]="RATE_LIMITED"
    RESULT_TIME["$MODEL_ID"]="$ELAPSED"
    QUOTA_LIMITED=$((QUOTA_LIMITED + 1))
    ;;
  403)
    printf "${R}🚫${N}  ⏱ %5.1fs     REGION BLOCKED\n" "$ELAPSED"
    RESULT_STATUS["$MODEL_ID"]="BLOCKED"
    RESULT_TIME["$MODEL_ID"]="$ELAPSED"
    REGION_BLOCKED=$((REGION_BLOCKED + 1))
    ;;
  *)
    ERROR_MSG=$(python3 -c "
import sys, json
try:
    data = json.loads(sys.stdin.read())
    print(data.get('error', {}).get('message', '')[:50])
except:
    print('')
" <<<"$BODY")
    printf "${R}✗${N}  ⏱ %5.1fs     ERROR: %s\n" "$ELAPSED" "$ERROR_MSG"
    RESULT_STATUS["$MODEL_ID"]="ERROR"
    RESULT_TIME["$MODEL_ID"]="$ELAPSED"
    RESULT_SNIPPET["$MODEL_ID"]="$ERROR_MSG"
    OTHER_ERROR=$((OTHER_ERROR + 1))
    ;;
  esac

  sleep 0.8 # be nice to the API
done <<<"$MODEL_IDS"

# ─── Build sorted list of working models ─────────────────────────────
echo ""
echo "${B}═══════════════ ⚡ PERFORMANCE RANKING — FASTEST → SLOWEST ═══════════════${N}"
echo ""

# Print header
printf "%-5s  %8s  %s\n" "RANK" "TIME" "MODEL → RESPONSE"
printf "%s\n" "-------------------------------------------------------------------------------"

# Sort working models by response time
RANK=1
for M in $(for k in "${!RESULT_STATUS[@]}"; do
  [[ "${RESULT_STATUS[$k]}" == "OK" ]] && echo "${RESULT_TIME[$k]}|$k"
done | sort -n | cut -d'|' -f2); do
  printf " #%-3d  ⏱%5.1fs   %s\n     %s\n\n" \
    "$RANK" \
    "${RESULT_TIME[$M]}" \
    "$M" \
    "   └─ ${RESULT_SNIPPET[$M]}"
  RANK=$((RANK + 1))
done

# ─── Summary ────────────────────────────────────────────────────────
echo ""
echo "${B}═══════════════════════ SUMMARY ═══════════════════════${N}"
echo " ${G}✓ Working:        $WORKING${N}"
echo " ${Y}⏳ Rate limited:   $QUOTA_LIMITED${N}"
echo " ${R}🚫 Region blocked: $REGION_BLOCKED${N}"
echo " ${R}✗ Other errors:   $OTHER_ERROR${N}"
echo " Total tested:     $TOTAL_MODELS"
echo "${B}═════════════════════════════════════════════════════════${N}"
echo ""

# Top picks
if [[ $WORKING -gt 0 ]]; then
  FASTEST=$(for k in "${!RESULT_STATUS[@]}"; do
    [[ "${RESULT_STATUS[$k]}" == "OK" ]] && echo "${RESULT_TIME[$k]}|$k"
  done | sort -n | head -1 | cut -d'|' -f2)
  FASTEST_TIME=${RESULT_TIME[$FASTEST]}

  echo "${G}🏆 FASTEST MODEL:${N} $FASTEST (${FASTEST_TIME}s)"
  echo ""
  echo "${C}💡 RECOMMENDATIONS FOR DAILY USE:${N}"
  echo "   • 🏆 Primary:     $FASTEST — fastest response, great for quick questions"

  # Get top 3
  TOP3=$(for k in "${!RESULT_STATUS[@]}"; do
    [[ "${RESULT_STATUS[$k]}" == "OK" ]] && echo "${RESULT_TIME[$k]}|$k"
  done | sort -n | head -3 | cut -d'|' -f2)

  TOP_LIST=($TOP3)
  if [[ ${#TOP_LIST[@]} -ge 2 ]]; then
    echo "   • 🥈 Backup 1:    ${TOP_LIST[1]} — when primary is busy/limited"
  fi
  if [[ ${#TOP_LIST[@]} -ge 3 ]]; then
    echo "   • 🥉 Backup 2:    ${TOP_LIST[2]} — second backup lane"
  fi
  echo ""
  echo "${Y}📌 TIPS FOR BEST PERFORMANCE:${N}"
  echo "   • Short prompts = faster responses (fewer tokens generated)"
  echo "   • Keep max_tokens low for quick chat; raise for long tasks"
  echo "   • One model at a time — don't run parallel tests/requests"
  echo "   • If all are limited: wait ~30 min or switch to a different provider"
else
  warn "No models responded successfully. Try again later — some may be on cooldown."
fi
echo ""
info "Test completed at: $(date '+%Y-%m-%d %H:%M:%S UTC')"
