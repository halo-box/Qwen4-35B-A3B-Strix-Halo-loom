#!/usr/bin/env bash
# bench/memory.sh PLAN — what each configuration takes on the GPU.
#
# Loom commits memory as requests grow (elastic backing), so a configuration is measured under load, not at load.
# PLAN has one configuration a line, "label | KEY=value settings for start.sh | REQUESTS TOKENS", smallest first:
# start the server, then send REQUESTS requests of ~TOKENS prompt tokens each, all at once, and record the peak GTT.
# The first configuration that fails ends the run. Writes results/memory/<plan name>.md:
#
#   | label | requests x tokens | GTT once loaded | GTT peak | result |
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1
PLAN=${1:?usage: bench/memory.sh PLAN}
. scripts/config.sh
. scripts/host.sh
LOGS=results/memory/$(basename "$PLAN" .txt); mkdir -p "$LOGS"
OUT=results/memory/$(basename "$PLAN" .txt).md
echo "| Configuration | Requests × prompt | GTT once loaded | GTT peak | Result |" > "$OUT"
echo "| --- | --- | ---: | ---: | --- |" >> "$OUT"

while IFS='|' read -r label settings load; do
    label=$(echo $label)
    [[ -z "$label" || "$label" == \#* ]] && continue
    read -r n tokens <<<"$load"
    log=$LOGS/${label// /-}.log
    # shellcheck disable=SC2086
    if env $settings ./start.sh restart > "$log" 2>&1 < /dev/null; then
        loaded=$(grep -o 'loaded in [0-9]*s, [0-9.]* of' "$log" | awk '{print $4 " GiB"}')
        if result=$(python3 -I - "http://$HOST:$PORT" "$SERVED_NAME" "$n" "$tokens" "$STRIX_SYSFS/mem_info_gtt_used" <<'EOF' 2>>"$log"
import json, random, sys, threading, time, urllib.request
base, model, n, tokens, gtt = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4]), sys.argv[5]
def post(path, body, timeout=7200):
    req = urllib.request.Request(base + path, json.dumps(body).encode(), {"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.load(r)
vocab = "river engine winter market signal garden bridge letter theory method paper field window".split()
rng = random.Random(1)
sample = " ".join(rng.choice(vocab) for _ in range(2000))
per_word = len(post("/tokenize", {"model": model, "content": sample})["tokens"]) / 2000
words = int(tokens / per_word)
peak, done, errors = 0, False, []
def sample_gtt():
    global peak
    while not done:
        peak = max(peak, int(open(gtt).read()))
        time.sleep(0.2)
def run(i):
    r = random.Random(100 + i)
    text = " ".join(r.choice(vocab) for _ in range(words)) + "\n\nWhat is the first word above? One word."
    try:
        post("/v1/chat/completions", {"model": model, "messages": [{"role": "user", "content": text}], "max_tokens": 16,
                                      "chat_template_kwargs": {"enable_thinking": False}})
    except Exception as e:  # noqa: BLE001
        errors.append(f"request {i}: {e}")
s = threading.Thread(target=sample_gtt); s.start()
ts = [threading.Thread(target=run, args=(i,)) for i in range(n)]
[t.start() for t in ts]; [t.join() for t in ts]
done = True; s.join()
print(f"{peak / 2**30:.1f} GiB")
if errors:
    print("; ".join(errors), file=sys.stderr); sys.exit(1)
EOF
        ); then status=ok; peak=$result; else status="failed under load, see $log"; peak=${result:--}; fi
    else
        loaded="-"; peak="-"; status=$(grep -m1 '^Error' "$log" || echo "failed, see $log")
    fi
    echo "| $label | $n × $tokens | $loaded | $peak | $status |" | tee -a "$OUT"
    journalctl --user -u "$UNIT" --no-pager -o cat >> "$log" 2>/dev/null || true
    ./stop.sh > /dev/null 2>&1
    [[ "$status" == ok ]] || break
    sleep 5
done < "$PLAN"
