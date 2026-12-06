#!/usr/bin/env bash
# bench/perf.sh LABEL [perf.py args] — loom-skills' own benchmark (skills/loom-benchmark/scripts/perf.py) against the
# running server: the numbers on the package card and in its pull requests. Defaults to the PR's run:
# --seed 7 --long, thinking off, one session. Appends a row to results/perf/perf_log.jsonl.
#
#   bench/perf.sh pr                  decode short / @2k / @32k, prefill 1k to 32k
#   bench/perf.sh pr --repeats 3      fewer prefill repeats
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
. scripts/config.sh
LABEL=${1:?usage: bench/perf.sh LABEL [perf.py args]}; shift
SKILLS_REV=1c921b994c7cc528235e3b29f42765e732270bf6
SKILLS=bench/data/loom-skills
if [[ "$(git -C "$SKILLS" rev-parse HEAD 2>/dev/null)" != "$SKILLS_REV" || ! -d $SKILLS/skills/loom-port-llm/starter ]]; then
    rm -rf "$SKILLS"
    git clone -q --filter=blob:none --no-checkout https://github.com/loom-fun/loom-skills.git "$SKILLS"
    git -C "$SKILLS" sparse-checkout set skills/loom-benchmark skills/loom-port-llm/starter scripts
    git -C "$SKILLS" checkout -q "$SKILLS_REV"
fi
"$VENV/bin/python" -c 'import requests, jinja2' 2>/dev/null || {
    if command -v uv >/dev/null; then uv pip install -q -p "$VENV" requests jinja2; else "$VENV/bin/pip" install -q requests jinja2; fi; }
mkdir -p results/perf
"$VENV/bin/python" -E -s "$SKILLS/skills/loom-benchmark/scripts/perf.py" "http://$HOST:$PORT" "$LABEL" \
    --model "$SERVED_NAME" --no-campaign --seed 7 --long --log "$PWD/results/perf/perf_log.jsonl" "$@" \
    | tee "results/perf/$LABEL.json"
