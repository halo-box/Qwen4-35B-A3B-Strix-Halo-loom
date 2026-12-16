#!/usr/bin/env bash
# start.sh — serve Qwen4-35B-A3B with AMD Loom (loom-serve), as a systemd user unit.
#
#   ./start.sh              start (no-op if already running)
#   ./start.sh restart      stop the running server, then start
#   ./start.sh --print      print the deployment document and the loom-serve command, and exit
#   ./start.sh [restart] -- <loom-serve args>   extra args, appended last
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

RESTART=0 PRINT=0 EXTRA=()
while (($#)); do
    case "$1" in
        restart) RESTART=1 ;;
        --print) PRINT=1 ;;
        --) shift; EXTRA=("$@"); break ;;
        *) echo "usage: ./start.sh [restart] [--print] [-- loom-serve args]" >&2; exit 1 ;;
    esac
    shift
done

# shellcheck source=scripts/config.sh
. scripts/config.sh
# shellcheck source=scripts/host.sh
. scripts/host.sh
[[ -n "$STRIX_RENDER" ]] || { echo "Error: no Strix Halo GPU (gfx1151) found; is the amdgpu driver loaded? Run ./setup.sh" >&2; exit 1; }
die() { echo "Error: $*" >&2; exit 1; }
step() { printf '\n\033[1m[%s] %s\033[0m\n' "$1" "$2"; }

GTT_USED=$STRIX_SYSFS/mem_info_gtt_used
GTT_TOTAL=$STRIX_SYSFS/mem_info_gtt_total

# ── Settings ─────────────────────────────────────────────────────────────────
# Loom commits memory as requests grow (elastic backing) and answers HTTP 503 when the budget is full,
# so the budget is the same ceiling the strix-llama recipe plans against: the smallest of the GTT limit
# minus GTT_MARGIN_GIB, RAM minus RAM_RESERVE_GIB, and RAM minus CMA-free RAM minus 6 GiB.
gtt_limit=$(awk '{print $1/2^30}' "$GTT_TOTAL")
ram=$(awk '/MemTotal/{print $2/2^20}' /proc/meminfo)
cma_free=$(awk '/CmaFree/{print $2/2^20}' /proc/meminfo)
BUDGET_GIB=$(awk -v g="$gtt_limit" -v r="$ram" -v m="$GTT_MARGIN_GIB" -v k="$RAM_RESERVE_GIB" -v c="${cma_free:-0}" \
    'BEGIN{a=g-m; b=r-k; d=r-c-6; x=(a<b?a:b); printf "%d", (x<d?x:d)}')
((BUDGET_GIB >= 34)) || die "only ${BUDGET_GIB} GiB of GPU memory is available; the model needs ~34 GiB for one short request: see README, Requirements"
[[ "$CONTEXT_PER_SLOT" =~ ^[0-9]+$ ]] && ((CONTEXT_PER_SLOT % 64 == 0 && CONTEXT_PER_SLOT <= MODEL_CONTEXT)) \
    || die "CONTEXT_PER_SLOT must be a multiple of 64 up to $MODEL_CONTEXT, got '$CONTEXT_PER_SLOT'"
# The package's head kernel fails to compile for more than 4 rows when max_sessions is set (README, Open work);
# without it, the server grows past 4 requests at once by itself.
[[ -z "$PARALLEL" || "$PARALLEL" =~ ^[1-4]$ ]] || die "PARALLEL must be empty (as many as memory admits) or 1-4, got '$PARALLEL'"
[[ -z "$DRAFT_N" ]] || { [[ "$DRAFT_N" =~ ^[0-9]+$ ]] && ((DRAFT_N <= 15)); } || die "DRAFT_N must be empty or 0-15, got '$DRAFT_N'"

[[ "$DRAFT_N" == 0 ]] && : "${CONTINUATION_EPOCHS:=1}"
[[ -z "$CONTINUATION_EPOCHS" || "$CONTINUATION_EPOCHS" == 1 || ( "$CONTINUATION_EPOCHS" == 2 && "$DRAFT_N" != 0 ) ]] \
    || die "CONTINUATION_EPOCHS must be 1, or 2 with DRAFT_N > 0, got '$CONTINUATION_EPOCHS'"
[[ -z "$PREFILL_CAPACITY" ]] || { [[ "$PREFILL_CAPACITY" =~ ^[0-9]+$ ]] && ((PREFILL_CAPACITY >= 1 && PREFILL_CAPACITY <= 32768)); } \
    || die "PREFILL_CAPACITY must be 1-32768, got '$PREFILL_CAPACITY'"
DEF="\"kind\": \"text\", \"context_capacity\": $CONTEXT_PER_SLOT"
for f in DRAFT_N:draft_depth PARALLEL:max_sessions MAX_TOKENS:max_tokens PREFILL_CAPACITY:prefill_capacity \
         CONTINUATION_EPOCHS:continuation_epochs ADMISSION_OVERTAKES:admission_overtakes ROWS:rows \
         CHECKPOINT_CAPACITY:checkpoint_capacity PREFIX_CACHE_CAPACITY:prefix_cache_capacity \
         SESSION_CACHE_CAPACITY:session_cache_capacity CACHE_TARGET_BYTES:cache_target_bytes \
         PENDING_REQUESTS:pending_requests; do
    n=${f%%:*}; v=${!n}; [[ -n "$v" ]] || continue
    [[ "$v" =~ ^[0-9]+$ ]] || die "$n must be a whole number, got '$v'"
    DEF+=", \"${f#*:}\": $v"
done
[[ -z "$WAIT_MODE" || "$WAIT_MODE" == active || "$WAIT_MODE" == blocking ]] || die "WAIT_MODE must be active or blocking"
[[ -z "$POOL_BACKING" || "$POOL_BACKING" == elastic || "$POOL_BACKING" == fixed ]] || die "POOL_BACKING must be elastic or fixed"
[[ -z "$PARAMETER_MODE" || "$PARAMETER_MODE" == file || "$PARAMETER_MODE" == direct ]] || die "PARAMETER_MODE must be file or direct"
DEPLOYMENT=$(cat <<EOF
{"name": "$SERVED_NAME",
 "model": {"path": "$MODEL_DIR/model.json", "preset": "$PRESET"},
 "definition": {$DEF}}
EOF
)
SERVE=("$VENV/bin/loom-serve" --model="$PWD/.local/serve.json" "--device=$DEVICE" --listen="$HOST:$PORT"
       --workers="$WORKERS" --memory_bytes="${BUDGET_GIB}gib")
[[ -n "$WAIT_MODE" ]] && SERVE+=(--wait_mode="$WAIT_MODE")
[[ -n "$POOL_BACKING" ]] && SERVE+=(--pool_backing="$POOL_BACKING")
[[ -n "$MEMORY_PREWARM" ]] && SERVE+=(--memory_prewarm_bytes="$MEMORY_PREWARM")
[[ -n "$PARAMETER_MODE" ]] && SERVE+=(--parameter_mode="$PARAMETER_MODE")
# shellcheck disable=SC2206
[[ -n "$EXTRA_ARGS" ]] && SERVE+=($EXTRA_ARGS)
SERVE+=("${EXTRA[@]}")
UNIT_CMD=(systemd-run --user --unit="$UNIT" --collect --quiet --same-dir
          -p LimitMEMLOCK=infinity -p KillSignal=SIGTERM -p TimeoutStopSec="${STOP_TIMEOUT:-60}"
          "${SERVE[@]}")

if ((PRINT)); then echo "$DEPLOYMENT"; printf '%q ' "${UNIT_CMD[@]}"; echo; exit 0; fi
[[ "$HOST" == 127.* || "$HOST" == localhost ]] \
    || echo "  warning: HOST=$HOST serves the network, and loom-serve has no API key: anyone who reaches the port can use the model" >&2

# ── 1. Setup ─────────────────────────────────────────────────────────────────
step 1/4 "Setup"
scripts/prepare.sh
echo "  engine: hrx-loom $("$VENV/bin/loom-serve" --version | awk '{print $2, $4}' | tr -d ')')"
echo "  model:  $(cat "$MODEL_DIR/.recipe-source")"

# ── 2. Launch ────────────────────────────────────────────────────────────────
step 2/4 "Launch"
if systemctl --user -q is-active "$UNIT"; then
    if ((RESTART)); then ./stop.sh; else echo "  already running; ./start.sh restart to restart it"; exit 0; fi
fi
systemctl --user reset-failed "$UNIT" 2>/dev/null || true
# A previous server that has not fully exited still holds its GPU memory; loading a
# second one on top of it is how the amdgpu driver ends up wedged.
if pids=$(pgrep -x 'loom-serve|llama-server'); then
    die "another loom-serve or llama-server is still running (pid $(echo $pids)); stop it first, or reboot if it cannot be killed"
fi
for _ in $(seq 60); do (($(awk '{print int($1/1073741824)}' "$GTT_USED") < 2)) && break; sleep 1; done
(($(awk '{print int($1/1073741824)}' "$GTT_USED") < 2)) || die "GTT still in use by something else; is another GPU program running?"
sync
mkdir -p .local
echo "$DEPLOYMENT" > .local/serve.json
"${UNIT_CMD[@]}"
echo "  unit $UNIT; $([[ -n $PARALLEL ]] && echo "at most $PARALLEL requests" || echo "as many requests as fit") at once, each up to $CONTEXT_PER_SLOT tokens, draft depth ${DRAFT_N:-of the preset}; budget ${BUDGET_GIB} of $(printf %.0f "$gtt_limit") GiB GTT"

# ── 3. Compile ───────────────────────────────────────────────────────────────
step 3/4 "Compile"
status() { curl -sf "http://$HOST:$PORT/v1/status" 2>/dev/null | python3 -I -c '
import json, sys
m = json.load(sys.stdin)["data"][0]["loom"]
print(m["registration"])
e = m.get("error")
if e: print(e["message"])' 2>/dev/null || true; }
t0=$SECONDS
while :; do
    systemctl --user -q is-active "$UNIT" \
        || { journalctl --user -u "$UNIT" --no-pager -n 30 >&2; die "the server stopped while compiling"; }
    st=$(status)
    case "${st%%$'\n'*}" in
        ready) break ;;
        failed) ./stop.sh >/dev/null; die "the model did not compile: ${st#*$'\n'}" ;;
    esac
    ((SECONDS - t0 < READY_TIMEOUT)) || { ./stop.sh >/dev/null; die "not ready after ${READY_TIMEOUT}s"; }
    sleep 1
done
echo "  compiled in $((SECONDS - t0))s"

# ── 4. Load and smoke test ───────────────────────────────────────────────────
# Loom reads the weights on the first request.
step 4/4 "Load and smoke test"
t0=$SECONDS
curl -sf "http://$HOST:$PORT/v1/chat/completions" -H 'Content-Type: application/json' -o .local/smoke.json \
    -d '{"model":"'"$SERVED_NAME"'","messages":[{"role":"user","content":"Reply with the single word: ready"}],"max_tokens":64,"chat_template_kwargs":{"enable_thinking":false}}' &
req=$!
while kill -0 $req 2>/dev/null; do
    avail=$(awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo)
    if ((avail < 4096)); then
        kill $req 2>/dev/null; ./stop.sh >/dev/null
        die "stopped: MemAvailable fell to $((avail / 1024)) GiB while loading"
    fi
    sleep 0.5
done
wait $req || die "smoke test failed; journalctl --user -u $UNIT"
reply=$(python3 -I -c 'import json,sys;print(json.load(open(sys.argv[1]))["choices"][0]["message"]["content"].strip())' .local/smoke.json)
echo "  model says: $reply"
echo "  loaded in $((SECONDS - t0))s, $(awk '{printf "%.1f",$1/2^30}' "$GTT_USED") of $(awk '{printf "%.0f",$1/2^30}' "$GTT_TOTAL") GiB GTT in use"
printf '\n\033[1;32m%s is now LIVE on http://%s:%s/v1\033[0m\n' "$SERVED_NAME" "$HOST" "$PORT"
