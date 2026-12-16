# Settings for start.sh. Every value can be overridden from the environment
# (CONTEXT_PER_SLOT=1048576 ./start.sh) or from a .env file next to start.sh (KEY=value lines);
# the environment wins over .env, and .env wins over these defaults.
# shellcheck shell=bash

# .env: KEY=value lines, data only, never sourced; the environment wins.
_env="$(dirname "${BASH_SOURCE[0]}")/../.env"
if [[ -f "$_env" ]]; then
    while IFS= read -r line; do
        [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
        [[ "$line" =~ ^([A-Z_][A-Z0-9_]*)=(.*)$ ]] || { echo "Error: bad .env line: $line" >&2; exit 1; }
        [[ -z "${!BASH_REMATCH[1]+x}" ]] && export "${BASH_REMATCH[1]}=${BASH_REMATCH[2]}"
    done < "$_env"
fi
_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# ── Engine ───────────────────────────────────────────────────────────────────
: "${LOOM_VERSION:=0.3.0}"             # hrx-loom from PyPI, installed into .venv
: "${VENV:=$_root/.venv}"
: "${UNIT:=qwen4-35b-a3b-loom}"        # the systemd user unit loom-serve runs as
: "${DEVICE:=amdgpu://?completion_spin_ns=4294967295}"  # active wait for GPU completions, as the package card measures
: "${WORKERS:=8}"                      # CPU workers for JIT, scheduling and media

# ── Model ────────────────────────────────────────────────────────────────────
: "${PACKAGE:=loom-fun/Qwen4-35B-A3B-UD-Q4_K_XL-loom}"
# main of loom-fun/Qwen4-35B-A3B-UD-Q4_K_XL-loom: PR #1 (prefill) with its fixes, PR #3, PR #5 and the DFlash2 drafter.
: "${REVISION:=da3648458a5fd85b7e354a98f38bb69aec30bc90}"
: "${PRESET:=vision-mtp}"
: "${GGUF_DIR:=$HOME/models/qwen4-35b-a3b}"   # unsloth's files, shared with the strix-llama recipe
: "${MODEL_DIR:=$HOME/models/qwen4-35b-a3b-loom}"  # the installed Loom package; its weights are hardlinks into GGUF_DIR
: "${SERVED_NAME:=Qwen4-35B-A3B}"

# ── Serving ──────────────────────────────────────────────────────────────────
: "${HOST:=127.0.0.1}"                 # loom-serve has no API key: keep it on loopback, or put a proxy in front
: "${PORT:=8080}"
: "${PARALLEL:=}"                      # empty: as many requests at once as memory admits; 1-4: at most that many
: "${CONTEXT_PER_SLOT:=262144}"        # tokens each request may use (prompt + reply), a multiple of 64, up to MODEL_CONTEXT
: "${MODEL_CONTEXT:=1048576}"
: "${DRAFT_N:=}"                       # draft depth; empty: the preset's 7 (MTP drafts at most 3); 0 turns drafting off
: "${MAX_TOKENS:=}"                    # default reply limit when a request sets none; empty: the preset's 65536

# ── Loom scheduling (deployment document; empty: the preset's or Loom's default) ─
: "${PREFILL_CAPACITY:=}"              # tokens admitted to one prefill submission across all requests, up to 32768; preset 16384
: "${CONTINUATION_EPOCHS:=}"           # device-fed decode epochs per scheduling turn, 1 or 2 (2 needs DRAFT_N > 0); preset 2
: "${ADMISSION_OVERTAKES:=}"           # smaller requests that may pass a blocked oldest one; 0 is FIFO; Loom's default: ROWS
: "${ROWS:=}"                          # resident rows allocated up front; the server grows past them; preset 4
: "${CHECKPOINT_CAPACITY:=}"           # pinned endpoint slots for /v1/checkpoints; preset 4
: "${PREFIX_CACHE_CAPACITY:=}"         # cached shared prompt prefixes; 0 turns the prefix cache off; Loom's default: automatic
: "${SESSION_CACHE_CAPACITY:=}"        # idle conversations kept for exact continuation; 0 turns it off; Loom's default: automatic
: "${CACHE_TARGET_BYTES:=}"            # soft size of the two caches above; Loom's default: 2 GiB
: "${PENDING_REQUESTS:=}"              # queued requests before HTTP 503; Loom's default: 32

# ── Loom server (loom-serve flags; empty: Loom's default) ────────────────────
: "${WAIT_MODE:=}"                     # active (default; a CPU core spins while the GPU works) | blocking
: "${POOL_BACKING:=}"                  # elastic (default; memory committed as used) | fixed (committed at load)
: "${MEMORY_PREWARM:=}"                # backing acquired when the pool starts, such as 40gib; default 0
: "${PARAMETER_MODE:=}"                # how weights are read: file (default) | direct

# ── Misc ─────────────────────────────────────────────────────────────────────
: "${EXTRA_ARGS:=}"                    # appended to loom-serve
: "${READY_TIMEOUT:=600}"              # seconds start.sh waits for the model to compile and load
: "${RAM_RESERVE_GIB:=10}"             # RAM kept for the OS (GTT is carved out of RAM); Mia's DGX Spark recipe keeps 9 GiB
: "${GTT_MARGIN_GIB:=2}"               # the memory budget stays this far under the GTT limit
