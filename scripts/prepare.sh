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

# ── GGUF files (resumable; verified against Hugging Face's sha256, which the .verified marker records) ──
# A file whose marker names another sha256 is checked again and replaced if it differs: unsloth has republished
# files under the same name and size.
fetch() {  # fetch FILE URL SIZE SHA256
    local f="$GGUF_DIR/$1" url=$2 size=$3 sha=$4
    [[ "$(cat "$f.verified" 2>/dev/null)" == "$sha" && $(stat -c %s "$f" 2>/dev/null || echo 0) -eq $size ]] && return
    rm -f "$f.verified"
    if [[ -f "$f" ]] && (($(stat -c %s "$f") >= size)); then
        echo "verifying $1"
        [[ $(stat -c %s "$f") -eq $size && "$(sha256sum "$f" | cut -d' ' -f1)" == "$sha" ]] \
            || { echo "$1 is another version; replacing it"; rm -f "$f"; }
    fi
    if [[ ! -f "$f" || $(stat -c %s "$f") -ne $size ]]; then
        mkdir -p "$(dirname "$f")"
        local have=0; [[ -f "$f" ]] && have=$(stat -c %s "$f")
        local free; free=$(df -Pk "$GGUF_DIR" | awk 'NR == 2 {print $4 * 1024}')
        ((free > size - have + 2**30)) || { echo "Error: not enough disk in $GGUF_DIR for $1" >&2; exit 1; }
        echo "downloading $1 ($(awk -v s="$size" 'BEGIN{printf "%.1f", s / 2^30}') GiB, resumes if interrupted)"
        curl -fL --progress-bar --retry 10 --retry-delay 5 -C - -o "$f" "$url"
        echo "verifying $1"
        [[ "$(sha256sum "$f" | cut -d' ' -f1)" == "$sha" ]] \
            || { echo "Error: $1 does not match its published sha256; delete it and re-run" >&2; exit 1; }
    fi
    echo "$sha" > "$f.verified"
}
mkdir -p "$GGUF_DIR"
UNSLOTH=https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF/resolve/400b9113d44de8dfb8541a690aebbeaf8f597d3b
DFLASH2=https://huggingface.co/loom-fun/Qwen4-35B-A3B-dflash2-GGUF/resolve/fa5e3c75a6f798427e28345ae7716dc4c0af20f9
UD=Qwen4-35B-A3B-UD-Q4_K_XL
DF=Qwen4-35B-A3B-DFlash2-Q8_0.gguf
fetch $UD-00001-of-00002.gguf $UNSLOTH/UD-Q4_K_XL/$UD-00001-of-00002.gguf \
    24719106144 df7f699db92f4950ec820c89925eb40d912ea6a4c3f0388610b37ffe8a9421e6
fetch $UD-00002-of-00002.gguf $UNSLOTH/UD-Q4_K_XL/$UD-00002-of-00002.gguf \
    11520258240 419b93856e79a6f2338160d98d3b6b75042c57786af92c3010405b7b808dc4b4
fetch mtp-Qwen4-35B-A3B-Q8_0.gguf $UNSLOTH/MTP/mtp-Qwen4-35B-A3B-Q8_0.gguf \
    2006805984 09ee7bbed8eb6e8108c4d5eadbfb34f24e899a74ebae65a6675e7b0d660d7cf6
fetch mmproj-BF16.gguf $UNSLOTH/mmproj-BF16.gguf \
    902822144 db3ccef727493272bd338ca87a3e186caaf5fe442118de1c561f7e07ac15a70e
# loom-fun's DFlash2 has the strix-llama recipe's DFlash2 file name but other contents: it gets its own folder.
fetch loom-dflash2/$DF $DFLASH2/$DF \
    420178784 5f3749e9b08b03a3de426dd5bdbc847bb156aaf9b170297aafafcb8bb6a18581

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
    "$VENV/bin/loom-fetch" "huggingface:$PACKAGE@$REVISION" --preset="$PRESET" \
        --origin="quantized=$ORIGIN" --origin="dflash2=$GGUF_DIR/loom-dflash2" \
        --materialize=share --no-input --quiet --output="$MODEL_DIR.new" >/dev/null
    echo "$want" > "$MODEL_DIR.new/.recipe-source"
    rm -rf "$MODEL_DIR"; mv "$MODEL_DIR.new" "$MODEL_DIR"
fi
