# Settings for start.sh. Every value can be overridden from the environment
# (PARALLEL=4 ./start.sh) or from a .env file next to start.sh (KEY=value lines);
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

# ── Engine ───────────────────────────────────────────────────────────────────
: "${BACKEND:=vulkan}"                # vulkan | rocm
case "$BACKEND" in
    rocm)   : "${IMAGE:=ghcr.io/halo-box/strix-llama.cpp:server-rocm-b13672@sha256:e5a9396b14e2662a393e77be038af6367fe8f54e8d285d423bb09b04feb77e5f}" ;;
    vulkan) : "${IMAGE:=ghcr.io/halo-box/strix-llama.cpp:server-vulkan-b13672@sha256:c6f9d90471e8df2839b4ea73c9d6a933a73578112e2d2a4891a30699752b695c}" ;;
    *) echo "Error: BACKEND must be rocm or vulkan, got '$BACKEND'" >&2; exit 1 ;;
esac
: "${SERVER_BIN:=}"                     # llama-server in an image whose entrypoint is not it; empty: the image's entrypoint
: "${CONTAINER_NAME:=qwen4-35b-a3b-strix}"

# ── Model ────────────────────────────────────────────────────────────────────
: "${MODEL_DIR:=$HOME/models/qwen4-35b-a3b}"
: "${MODEL_FILE:=Qwen4-35B-A3B-UD-Q4_K_XL-00001-of-00002.gguf}"  # the first of two shards
: "${VISION:=1}"                        # image input (the model's own vision tower, 0.9 GB)
: "${MMPROJ_FILE:=mmproj-F16.gguf}"
: "${SERVED_NAME:=Qwen4-35B-A3B}"

# ── Serving ──────────────────────────────────────────────────────────────────
: "${HOST:=127.0.0.1}"                 # 0.0.0.0 publishes on the LAN; set API_KEY then
: "${PORT:=8080}"
: "${API_KEY:=}"
: "${PARALLEL:=8}"                     # requests served at once, each with its own CONTEXT_PER_SLOT window; auto = as many as fit
: "${CONTEXT_PER_SLOT:=262144}"        # tokens each request may use (prompt + reply); up to MODEL_CONTEXT; auto = the largest that fits PARALLEL
: "${MODEL_CONTEXT:=1048576}"          # the model's native window
: "${KV_UNIFIED:=0}"                   # 1: one shared pool of PARALLEL x CONTEXT_PER_SLOT instead of a window per slot
: "${KV_DTYPE:=q8_0}"                  # KV cache type
: "${UBATCH:=2048}"                    # prompt batch
: "${BATCH:=$UBATCH}"
: "${LAZY_MODE:=on-direct}"            # PLE n-gram table (16 x 10M rows, 10.7 GiB): on-direct reads its rows from disk; off keeps it in host RAM
: "${CTX_CHECKPOINTS:=4}"              # recurrent-state checkpoints per slot (host RAM; default 32)
: "${CACHE_RAM:=0}"                    # host prompt cache in MiB (0 = off; default 8192)
: "${LOAD_MODE:=none}"                 # none | dio | mmap. Not mmap: on Vulkan it intermittently wedges amdgpu, on ROCm KFD refuses it

# ── Speculative decoding ─────────────────────────────────────────────────────
: "${DRAFT:=mtp}"                      # mtp (unsloth's MTP head) | dflash (RadixArk's DFlash2; needs an engine past b13672) | none
case "$DRAFT" in
    mtp)    : "${DRAFT_FILE:=mtp-Qwen4-35B-A3B-Q8_0.gguf}"; : "${SPEC_TYPE:=draft-mtp}"; : "${DRAFT_N:=3}" ;;
    dflash) : "${DRAFT_FILE:=Qwen4-35B-A3B-DFlash2-Q8_0.gguf}"; : "${SPEC_TYPE:=draft-dflash2}"; : "${DRAFT_N:=3}" ;;
    none)   : "${DRAFT_FILE:=}" ;;
    *) echo "Error: DRAFT must be mtp, dflash or none, got '$DRAFT'" >&2; exit 1 ;;
esac
: "${DRAFT_ADAPTIVE:=1}"               # size each draft from measured acceptance (the 27B recipe's choice; not measured here yet)
: "${SPEC_DRAFT_MAX_SLOTS:=0}"         # draft only while at most this many requests generate (0 = always)
: "${DRAFT_P_MIN:=0}"                 # stop a draft chain below this draft probability
: "${SPEC_N_RS_SEQ:=-1}"               # recurrent rollback snapshots per slot (#147); -1 follows DRAFT_N, 0 disables the fast path

# ── Sampling defaults (Qwen's thinking-mode values; a request's own values win) ─
: "${TEMPERATURE:=1.0}"
: "${TOP_P:=0.95}"
: "${TOP_K:=20}"
: "${MIN_P:=0}"

# ── Misc ─────────────────────────────────────────────────────────────────────
: "${EXTRA_ARGS:=}"                    # appended to llama-server; they win over the above
: "${READY_TIMEOUT:=1200}"             # seconds start.sh waits for /health
# GPU memory. Vulkan from bench/memory.sh (UD-Q4_K_XL, MTP and vision on, ubatch 2048, PLE table on disk), GTT once loaded:
# 32.0 GiB at 1 x 262k, 43.9 at 4, 63.3 at 8, 43.5 at 1 x 1M, 61.7 at 2, 84.2 at 3. KV is 3.5 GiB a 262k window (6.4 with f16);
# compute grows ~1.4 GiB with each 262k of total context, so it is carried in KV_GIB_PER_262K. The fit is high by at most 3 GiB.
# ROCm, same plans: 32.4 GiB at 1 x 262k, 45.8 at 4, 65.4 at 8, 45.3 at 1 x 1M, 64.7 at 2; 0.5 GiB more fixed compute.
: "${MODEL_GIB:=24.1}"                 # the model, its MTP head and vision tower (DFlash2 is 1.5 GiB smaller)
if [[ $BACKEND == rocm ]]; then
    : "${COMPUTE_GIB:=3.5}"
    : "${KV_GIB_PER_262K:=$([[ $KV_DTYPE == q8_0 ]] && echo 4.9 || echo 7.8)}"
else
    : "${COMPUTE_GIB:=3.0}"
    : "${KV_GIB_PER_262K:=$([[ $KV_DTYPE == q8_0 ]] && echo 4.9 || echo 7.8)}"  # KV, index cache, recurrent state, MTP KV and compute growth of one 262,144-token window
fi
: "${RAM_RESERVE_GIB:=10}"             # RAM kept for the OS (GTT is carved out of RAM); Mia's DGX Spark recipe keeps 9 GiB
: "${GTT_MARGIN_GIB:=2}"               # the memory plan stays this far under the GTT limit
