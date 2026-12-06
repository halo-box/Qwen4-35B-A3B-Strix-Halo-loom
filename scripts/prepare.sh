#!/usr/bin/env bash
# prepare.sh — one-time setup, safe to re-run: the Loom SDK, the model files, then the Loom package.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
. scripts/config.sh

# ── Loom SDK (hrx-loom from PyPI, in .venv) ──────────────────────────────────
if [[ "$("$VENV/bin/loom-serve" --version 2>/dev/null | awk '{print $2}')" != "$LOOM_VERSION" ]]; then
    echo "installing hrx-loom $LOOM_VERSION into $VENV"
    if command -v uv >/dev/null; then
        uv venv -q --allow-existing -p 3.12 "$VENV"
        uv pip install -q -p "$VENV" "hrx-loom[hf]==$LOOM_VERSION"
    else
        python3 -m venv "$VENV"
        "$VENV/bin/pip" install -q "hrx-loom[hf]==$LOOM_VERSION"
    fi
fi

# ── GGUF files (resumable; verified once against Hugging Face's sha256) ──────
fetch() {  # fetch FILE URL SIZE SHA256
    local f="$GGUF_DIR/$1" url=$2 size=$3 sha=$4
    if [[ ! -f "$f" || $(stat -c %s "$f") -ne $size ]]; then
        local have=0; [[ -f "$f" ]] && have=$(stat -c %s "$f")
        local free; free=$(df -Pk "$GGUF_DIR" | awk 'NR == 2 {print $4 * 1024}')
        ((free > size - have + 2**30)) || { echo "Error: not enough disk in $GGUF_DIR for $1" >&2; exit 1; }
        echo "downloading $1 ($(awk -v s="$size" 'BEGIN{printf "%.1f", s / 2^30}') GiB, resumes if interrupted)"
        curl -fL --progress-bar --retry 10 --retry-delay 5 -C - -o "$f" "$url"
    fi
    if [[ ! -f "$f.verified" ]]; then
        echo "verifying $1"
        [[ "$(sha256sum "$f" | cut -d' ' -f1)" == "$sha" ]] \
            || { echo "Error: $1 does not match its published sha256; delete it and re-run" >&2; exit 1; }
        touch "$f.verified"
    fi
}
mkdir -p "$GGUF_DIR"
UNSLOTH=https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF/resolve/0813a7b787906bca5b033be7a99fc952497374c5
UD=Qwen4-35B-A3B-UD-Q4_K_XL
fetch $UD-00001-of-00002.gguf $UNSLOTH/UD-Q4_K_XL/$UD-00001-of-00002.gguf \
    24719106144 c70ce391c1a6bb464837e52c5c5648292cb48b7ab38fb01b2238ed0676b97cb8
fetch $UD-00002-of-00002.gguf $UNSLOTH/UD-Q4_K_XL/$UD-00002-of-00002.gguf \
    11520258240 419b93856e79a6f2338160d98d3b6b75042c57786af92c3010405b7b808dc4b4
fetch mtp-Qwen4-35B-A3B-Q8_0.gguf $UNSLOTH/MTP/mtp-Qwen4-35B-A3B-Q8_0.gguf \
    2006805984 397b01d27efe1fc0f3f53bafb33f9d4f065cb1c22d7e4b5d042823e03b571f89
fetch mmproj-BF16.gguf $UNSLOTH/mmproj-BF16.gguf \
    902822144 db3ccef727493272bd338ca87a3e186caaf5fe442118de1c561f7e07ac15a70e

# ── Loom package (programs from the hub; weights hardlinked from GGUF_DIR) ───
# loom-fetch takes a local origin laid out as the hub repository is.
ORIGIN=$GGUF_DIR/loom-origin
mkdir -p "$ORIGIN/UD-Q4_K_XL" "$ORIGIN/MTP"
ln -sfn ../../$UD-00001-of-00002.gguf "$ORIGIN/UD-Q4_K_XL/$UD-00001-of-00002.gguf"
ln -sfn ../../$UD-00002-of-00002.gguf "$ORIGIN/UD-Q4_K_XL/$UD-00002-of-00002.gguf"
ln -sfn ../../mtp-Qwen4-35B-A3B-Q8_0.gguf "$ORIGIN/MTP/mtp-Qwen4-35B-A3B-Q8_0.gguf"
ln -sfn ../mmproj-BF16.gguf "$ORIGIN/mmproj-BF16.gguf"
want="$PACKAGE@$REVISION $PRESET"
if [[ "$(cat "$MODEL_DIR/.recipe-source" 2>/dev/null)" != "$want" ]]; then
    echo "installing $PACKAGE@${REVISION:0:12} ($PRESET) into $MODEL_DIR"
    rm -rf "$MODEL_DIR.new"
    "$VENV/bin/loom-fetch" "huggingface:$PACKAGE@$REVISION" --preset="$PRESET" --origin="quantized=$ORIGIN" \
        --materialize=share --no-input --quiet --output="$MODEL_DIR.new" >/dev/null
    echo "$want" > "$MODEL_DIR.new/.recipe-source"
    rm -rf "$MODEL_DIR"; mv "$MODEL_DIR.new" "$MODEL_DIR"
fi
