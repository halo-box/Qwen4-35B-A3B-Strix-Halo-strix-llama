#!/usr/bin/env bash
# prepare.sh — one-time setup, safe to re-run: the model files, then the engine image.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
. scripts/config.sh

# ── Model files (resumable; verified once against Hugging Face's sha256) ─────
fetch() {  # fetch FILE URL SIZE SHA256 DEFAULT_NAME; only the default files are downloaded
    local f="$MODEL_DIR/$1" url=$2 size=$3 sha=$4
    if [[ "$1" != "$5" ]]; then
        [[ -f "$f" ]] || { echo "Error: $f not found" >&2; exit 1; }
        return 0
    fi
    if [[ ! -f "$f" || $(stat -c %s "$f") -ne $size ]]; then
        local have=0; [[ -f "$f" ]] && have=$(stat -c %s "$f")
        local free; free=$(df -Pk "$MODEL_DIR" | awk 'NR == 2 {print $4 * 1024}')
        ((free > size - have + 2**30)) || { echo "Error: not enough disk in $MODEL_DIR for $1" >&2; exit 1; }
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
mkdir -p "$MODEL_DIR"
UNSLOTH=https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF/resolve/main
DFLASH2=https://huggingface.co/dzannotti/Qwen4-35B-A3B-DFlash2-GGUF/resolve/main
UD=Qwen4-35B-A3B-UD-Q4_K_XL
fetch "$MODEL_FILE" $UNSLOTH/UD-Q4_K_XL/$UD-00001-of-00002.gguf \
    24719106144 c70ce391c1a6bb464837e52c5c5648292cb48b7ab38fb01b2238ed0676b97cb8 $UD-00001-of-00002.gguf
if [[ "$MODEL_FILE" == $UD-00001-of-00002.gguf ]]; then
    fetch $UD-00002-of-00002.gguf $UNSLOTH/UD-Q4_K_XL/$UD-00002-of-00002.gguf \
        11520258240 419b93856e79a6f2338160d98d3b6b75042c57786af92c3010405b7b808dc4b4 $UD-00002-of-00002.gguf
fi
case "$DRAFT" in
    mtp) fetch "$DRAFT_FILE" $UNSLOTH/MTP/mtp-Qwen4-35B-A3B-Q8_0.gguf \
        2006805984 397b01d27efe1fc0f3f53bafb33f9d4f065cb1c22d7e4b5d042823e03b571f89 mtp-Qwen4-35B-A3B-Q8_0.gguf ;;
    dflash) fetch "$DRAFT_FILE" $DFLASH2/Qwen4-35B-A3B-DFlash2-Q8_0.gguf \
        431124128 7a6e254e55add62e4b346d1ba40b6c87f0fdeafe2183fe22cfa4b929e36f81a9 Qwen4-35B-A3B-DFlash2-Q8_0.gguf ;;
esac
if [[ "$VISION" == 1 ]]; then
    fetch "$MMPROJ_FILE" $UNSLOTH/mmproj-F16.gguf \
        899283200 3805de49141d2695d7d399ec67766b9f9d9b5f7b00050c1f3e78b3793be77ac6 mmproj-F16.gguf
fi

# ── Engine image: strix-llama.cpp's own, pinned in scripts/config.sh ─────────
docker image inspect "$IMAGE" >/dev/null 2>&1 || docker pull "$IMAGE" \
    || { echo "Error: could not pull $IMAGE" >&2; exit 1; }
