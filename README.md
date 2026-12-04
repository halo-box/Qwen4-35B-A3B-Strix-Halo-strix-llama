
<p align="center"><img src="media/halo-box.png" alt="Halo Box" width="220"></p>

<h1 align="center">Qwen4-35B-A3B on AMD Strix Halo</h1>

This recipe serves Qwen4-35B-A3B (MoE, 35B total, 3B active per token) from one 128 GB AMD Strix Halo through an
OpenAI-compatible API. Several requests run at once, each with its own context window, and the model's MTP head
speeds up decode. It uses the official [strix-llama.cpp](https://github.com/halo-box/strix-llama.cpp) images, so
nothing is built on your machine.

> **Status: partly measured.** The scripts are the sibling
> [27B recipe](https://github.com/halo-box/Qwen3.8-27B-Strix-Halo-strix-llama)'s. Memory is measured on both backends up to
> 8 × 262k and 2-3 × 1M. Speed figures are open (see [Open work](#open-work)).

## At a glance

| | Vulkan (default) | ROCm (`BACKEND=rocm`) |
| --- | ---: | ---: |
| Requests at once, each with a 262,144-token window | 8 | 8 |
| Decode, one request (prose / code) | 52.2 / 72.0 tok/s | 50.2 / 66.2 tok/s |
| Decode, 8 requests together (prose / code) | 69.3 / 90.9 tok/s | 62.3 / 81.0 tok/s |
| Prefill, 32k / 128k-token prompt | 2,004 / 1,719 tok/s | 2,123 / 1,851 tok/s |
| GPU memory, once loaded | 63.3 GiB | 65.4 GiB |

## Quick start

You need a Strix Halo with 128 GB, Linux with Docker, and about 45 GB of free disk, preferably an SSD (the PLE
table is read from it during decode).

```bash
git clone https://github.com/halo-box/Qwen4-35B-A3B-Strix-Halo-strix-llama.git
cd Qwen4-35B-A3B-Strix-Halo-strix-llama
./setup.sh      # checks the host and offers to fix it; kernel parameter changes need a reboot
./start.sh      # BACKEND=rocm ./start.sh for ROCm
```

The first start downloads the model (about 36.4 GiB into `~/models/qwen4-35b-a3b`), checks each file against
Hugging Face's sha256, pulls the engine image and loads the model. A download that stops resumes where it left off.
When the smoke test passes, `start.sh` prints `Qwen4-35B-A3B is now LIVE on http://127.0.0.1:8080/v1`.

## Using the server

```bash
curl -s http://127.0.0.1:8080/v1/chat/completions -H 'Content-Type: application/json' -d '{
  "model": "Qwen4-35B-A3B",
  "messages": [{"role": "user", "content": "Write a Python fibonacci function."}],
  "max_tokens": 2000
}'
```

Any OpenAI client works with `base_url="http://127.0.0.1:8080/v1"` and the model `Qwen4-35B-A3B`. Streaming and tool
calls work. The model thinks before it answers and returns that text as `reasoning_content`, so give replies enough
`max_tokens`. To turn thinking off, send `"chat_template_kwargs": {"enable_thinking": false}`. For less or more
thinking, send `"chat_template_kwargs": {"reasoning_effort": "low"}` (or `xhigh`; `high` is the default). Do not turn
thinking off with `reasoning_effort: "off"`: the server passes `enable_thinking: true` by default, and the template
rejects that pair with HTTP 500.
The server samples with the model card's thinking-mode values
(temperature 1.0, top-p 0.95, top-k 20, min-p 0, no presence or repetition penalty). Values in a request override
them. With thinking off, the card recommends temperature 0.7, top-p 0.8, top-k 20 and `presence_penalty` 1.5: send
those with the request, as the server's defaults cannot follow the thinking mode.

```bash
./start.sh restart                     # after changing a setting; a bad setting leaves the running server alone
./start.sh --print                     # print the docker command and exit
./stop.sh                              # stop the server and free the GPU memory
docker logs -f qwen4-35b-a3b-strix     # server log
```

### Images

The model's own vision tower is on by default. `VISION=0` turns it off. Send images as OpenAI content parts:

```bash
IMG=$(base64 -w0 photo.jpg)
curl -s http://127.0.0.1:8080/v1/chat/completions -H 'Content-Type: application/json' -d '{
  "model": "Qwen4-35B-A3B",
  "messages": [{"role": "user", "content": [
    {"type": "image_url", "image_url": {"url": "data:image/jpeg;base64,'"$IMG"'"}},
    {"type": "text", "text": "What is in this picture?"}]}],
  "max_tokens": 2000
}'
```

### Ports and serving other machines

| Port | What | Listens on | Set with |
| --- | --- | --- | --- |
| 8080/tcp | the API (`/v1`), `/dashboard`, `/metrics`, `/health` | `127.0.0.1` | `PORT`, `HOST` |
| 5555/tcp | sparkDash, only while `bench/sparkdash.py` runs | `127.0.0.1` | nothing to set |

Nothing else listens. By default only the machine itself can reach the server. To serve other machines, set an API
key and the address to listen on, then restart:

```bash
API_KEY=$(openssl rand -hex 24) HOST=0.0.0.0 ./start.sh restart     # or put both in .env
```

Clients then send `Authorization: Bearer <API_KEY>`. `/health` answers without the key.

Docker publishes the port with its own firewall rules, which come before ufw (Ubuntu) and firewalld (Fedora). So in
the usual setup the port is open as soon as `HOST` allows it, and a ufw or firewalld rule neither opens nor closes it.
To limit who can connect, set `HOST` to one of the machine's addresses, or add a rule to Docker's `DOCKER-USER`
chain. This one allows only the local network (change `192.168.0.0/16` to yours):

```bash
sudo iptables -I DOCKER-USER -p tcp --dport 8080 ! -s 192.168.0.0/16 -j DROP
```

A `DOCKER-USER` rule is lost at reboot. To keep it, save it with your distro's tool, such as `iptables-persistent`
on Debian and Ubuntu.

### Dashboard and metrics

`http://<host>:8080/dashboard` is the server's own dashboard. It shows decode and prefill speed live and over the
last ten minutes, draft acceptance, each request's progress and KV use, the last requests and the configuration. It
asks for the API key when one is set. `http://<host>:8080/metrics` serves the same counters to Prometheus.

## Context windows: 262k or 1M

The model's native window is 1,048,576 tokens. Of its 40 layers, only 10 are full-attention layers, each with 2 KV
heads. The others are Gated DeltaNet layers with a fixed-size state. So a window costs little: 3.5 GiB of KV per
262,144 tokens on Vulkan with a q8_0 cache, plus about 1.4 GiB of compute buffers that grow with the total context.
The server allocates each window when it starts, so a larger window costs memory, not speed at the same depth.

| Profile | Settings | Requests × window | GPU memory once loaded |
| --- | --- | --- | ---: |
| Default | none | 8 × 262,144 | 63.3 GiB |
| Full window | `PARALLEL=auto CONTEXT_PER_SLOT=1048576` | 4 × 1,048,576 with 108.8 GiB of budget | ~105 GiB (3 × 1M: 84.2 GiB) |
| Long windows for eight | `PARALLEL=8 CONTEXT_PER_SLOT=auto` | 8 × ~528k | ~106 GiB |
| Shared pool | `PARALLEL=8 CONTEXT_PER_SLOT=131072 KV_UNIFIED=1` | 8 sharing 1,048,576 tokens | not measured |

The model card suggests up to 262,144 tokens of reasoning and 131,072 of answer for agentic tasks. That is more than a
whole 262k window, prompt not counted. For long agentic runs, use the full-window profile or the shared pool.

In the shared pool, any one request can grow to the whole pool, so the pool must not pass the model's 1,048,576
tokens. A pool of 8 × 327,680 tokens made the server size its buffers for 2.6M-token requests: GTT reached 110 GiB in
ten seconds, and `start.sh` killed the load. When the pool is full, new tokens have nowhere to go.
`bench/plans/window.txt` measures the speed of each profile.

## Performance

`bench/plans/backend.txt`, sparkDash with the settings of Mia's Qwen3.8 recipes (as in the 27B recipe), 8 × 262k,
q8_0 KV, MTP with adaptive drafts. Decode is the median of three runs; aggregate is all requests together. One sweep
each, so a row can vary by several percent.

| | Vulkan | ROCm | ROCm + #347 |
| --- | ---: | ---: | ---: |
| Decode, prose, 1 / 4 / 8 requests (aggregate) | 52.2 / 63.6 / 69.3 tok/s | 50.2 / 57.9 / 62.3 tok/s | 49.2 / 60.2 / 60.8 tok/s |
| Decode, code, 1 / 4 / 8 requests (aggregate) | 72.0 / 87.6 / 90.9 tok/s | 66.2 / 78.5 / 81.0 tok/s | 65.8 / 84.7 / 81.6 tok/s |
| Prefill, 8k / 32k / 128k | 1,989 / 2,004 / 1,719 tok/s | 2,169 / 2,123 / 1,851 tok/s | 2,177 / 2,145 / 1,851 tok/s |

Vulkan ran on the pinned b13672 image. Nothing between it and master `4b4ec2d` touches Vulkan, so its numbers hold
for that image too. ROCm ran on a local image of master `4b4ec2d`, which has #345 and is the same code as the first
published image after b13672. ROCm + #347 is a local image of
[#347](https://github.com/halo-box/strix-llama.cpp/pull/347), which this recipe does not ship.

Vulkan decodes 4 to 12% faster than ROCm, and ROCm prefills 6 to 9% faster. Decode is most of the time in an agent
or chat session, so Vulkan is the default. #347's faster HIP decode (+7.7% tg128 without a draft) does not show
through MTP drafts at this level of noise.

## Memory

`bench/memory.sh bench/plans/memory-vulkan.txt`, Vulkan, q8_0 KV, ubatch 2048, MTP and vision on, the PLE table on
disk, after a fresh boot:

| Requests × window | KV, index cache, recurrent state, MTP KV | GTT once loaded |
| --- | ---: | ---: |
| 1 × 262,144 | 3.5 GiB | 32.0 GiB |
| 4 × 262,144 | 14.1 GiB | 43.9 GiB |
| 8 × 262,144 (default) | 28.3 GiB | 63.3 GiB |
| 1 × 262,144, f16 KV | 6.4 GiB | 34.4 GiB |
| 1 × 1,048,576 | 13.4 GiB | 43.5 GiB |
| 2 × 1,048,576 | 26.8 GiB | 61.7 GiB |
| 3 × 1,048,576 | 40.2 GiB | 84.2 GiB |

ROCm, same plans (`memory-rocm.txt`): 32.4, 45.8 and 65.4 GiB at 1, 4 and 8 × 262k, 35.4 GiB with an f16 cache,
45.3 and 64.7 GiB at 1 and 2 × 1M. That is 0.4 to 2 GiB more than Vulkan, in the compute buffers.

The model, its MTP head and the vision tower take 24.1 GiB on the GPU. The memory plan in `start.sh` counts 27.1 GiB
(27.6 on ROCm) plus 4.9 GiB for each 262,144 tokens of total context (`MODEL_GIB`, `COMPUTE_GIB`,
`KV_GIB_PER_262K`). That is above
every row here, by at most 3 GiB. Under load Vulkan takes more than once loaded, as it fills pages when prompts grow.
That peak is not measured yet.

Qwen4 also has a PLE n-gram table: 16 heads of about 10M rows, 10.7 GiB. The server only looks up a few rows of it
for each token. With `LAZY_MODE=on-direct` (the default, as in the Flash-Next recipe) it reads them from disk and keeps
none of the table in RAM. With `LAZY_MODE=off` the table takes 10.7 GiB of host RAM, which the memory plan does not
count.
The DFlash2 draft is 0.4 GiB, against the MTP head's 1.9 GiB.

The memory plan in `start.sh` uses these figures (`MODEL_GIB`, `COMPUTE_GIB`, `KV_GIB_PER_262K`). `start.sh` refuses a
configuration that needs more than the smallest of three limits:

- the GTT limit minus 2 GiB
- `MemTotal` minus 10 GiB (Mia's DGX Spark recipe keeps 9 GiB free)
- `MemTotal` minus `CmaFree` minus 6 GiB

## Configuration

Settings live in [`scripts/config.sh`](scripts/config.sh). Override them in the environment (`PARALLEL=4 ./start.sh`)
or in a `.env` file next to `start.sh`. `start.sh` reads `.env` as `KEY=value` lines and never runs it. Arguments
after `--` go to `llama-server` last (`./start.sh restart -- --verbose`), and `start.sh` passes on every `LLAMA_ARG_*`
variable.

| Variable | Default | Meaning |
| --- | --- | --- |
| `BACKEND` | `vulkan` | `vulkan` or `rocm`. The image and the memory figures follow it |
| `IMAGE` | per backend | the engine image |
| `SERVER_BIN` | none | the path of `llama-server` in an `IMAGE` whose entrypoint is something else |
| `MODEL_DIR` | `~/models/qwen4-35b-a3b` | where the model files are, or where they download to |
| `HOST` / `PORT` / `API_KEY` | `127.0.0.1` / `8080` / none | set `API_KEY` before `HOST=0.0.0.0` |
| `PARALLEL` | `8` | requests served at once, each with its own window; `auto` serves as many as fit |
| `CONTEXT_PER_SLOT` | `262144` | tokens each request may use, prompt and reply, up to 1,048,576; `auto` picks the largest window that fits `PARALLEL` requests |
| `KV_UNIFIED` | `0` | `1`: one pool of `PARALLEL` × `CONTEXT_PER_SLOT` tokens that all requests share |
| `KV_DTYPE` | `q8_0` | KV cache type |
| `UBATCH` | `2048` | prompt batch size |
| `LAZY_MODE` | `on-direct` | the PLE n-gram table: `on-direct` reads its rows from disk, `off` keeps it in host RAM (10.7 GiB) |
| `DRAFT` | `mtp` | `mtp` (unsloth's MTP head), `dflash` (RadixArk's DFlash2, needs an image past b13672) or `none` |
| `DRAFT_N` / `DRAFT_FILE` | `3` / per draft | draft length and file |
| `DRAFT_ADAPTIVE` | `1` | size each draft from measured acceptance instead of always drafting `DRAFT_N` |
| `SPEC_DRAFT_MAX_SLOTS` | `0` | draft only while at most this many requests generate; 0 drafts always |
| `VISION` | `1` | image input |
| `TEMPERATURE` / `TOP_P` / `TOP_K` / `MIN_P` | `1.0` / `0.95` / `20` / `0` | default sampling, the model's own |
| `CTX_CHECKPOINTS` / `CACHE_RAM` | `4` / `0` | per-request state checkpoints and the host prompt cache; both grow host RAM over time |

### What `start.sh` does

1. `scripts/prepare.sh` downloads any missing model file and pulls the engine image.
2. The memory plan works out what the configuration takes on the GPU and refuses one that does not fit. The error
   says how many requests would fit.
3. `start.sh` checks the arguments with `llama-server` in a throwaway container, so a typo leaves a running server
   alone. It refuses to start while another `llama-server` runs.
4. While the model loads, `start.sh` shows the memory loaded so far. It kills the server at once if GTT passes the
   budget or the host's usable memory drops under 4 GiB.
5. One chat completion runs as a smoke test, then the LIVE message appears.

`FOREGROUND=1 ./start.sh` stays attached to the server's log and exits with its exit code, for a systemd unit.

## Open work

- **Engine pin.** The images are b13672 (master `94ec9a3dd`, the Qwen4 port). Master `4b4ec2dbd` adds HIP QSA
  prefill for this model's GQA 8 and a q8_0 K/V cache
  ([#345](https://github.com/halo-box/strix-llama.cpp/pull/345)): without it, ROCm prefill at depth falls back to the
  CPU or to the masked route. Pin the first published image built from it. Faster HIP decode
  ([#347](https://github.com/halo-box/strix-llama.cpp/pull/347), +7.7% tg128) is not merged and is not in this recipe.
- **DFlash2.** Serving the DFlash2 draft needs the Qwen4 DFlash2 support, which is not on master yet. `DRAFT=dflash`
  is ready for an image that has it, and `bench/plans/draft.txt` compares it with the MTP head.
- **Device lost after a long uptime.** Before a reboot, after 6.5 days of GPU work in one boot, the 4 × 262k load
  failed with `vk::DeviceLostError` and `Couldn't update BO_VA (-12)`. After the reboot the same load and every larger
  one passed, so it was the boot's state: the failure the Flash-Next and 27B notes describe.
- **The PLE table on disk.** `LAZY_MODE=on-direct` is not yet measured against `off` on this model.
- **Measurements.** `bench/memory.sh` (both memory plans), then `bench/plans/draft.txt`, `prefill.txt`, `slots.txt`,
  `window.txt` and `readme.txt` with `bench/sweep.sh`, then `bench/quality.sh` and `tests/check.py --window --long`.
  They set the defaults, the tables above and the figures in `scripts/config.sh`.

## Checks

```bash
python3 tests/check.py              # chat, streaming, tool call, image, a prompt the size of the window refused
python3 tests/check.py --window     # also a request that fills the window exactly
python3 tests/check.py --long 8     # also 8 requests at once, each with 3/4 of a window (hours)
tests/host_test.sh                  # GPU detection against fake KFD topologies, no GPU needed
tests/bootloader_test.sh            # setup.sh's package and kernel parameter steps on each boot loader, in containers
```

The checks against a running server have not run on this model yet.

## Requirements

- Any Strix Halo (Ryzen AI Max, gfx1151), from any vendor, with 128 GB. On 64 GB the model fits with one short window
  at most. That is not tested.
- The BIOS UMA or dedicated graphics memory set to its minimum. The GPU uses GTT, and a carve-out takes memory from
  it.
- GTT raised to `MemTotal` minus 10 GiB (`ttm.pages_limit`, `amdgpu.gttsize`) and `amd_iommu=off`. `./setup.sh`
  works out the values from your RAM and asks before it adds them.
- Linux with the amdgpu driver. Kernel 7.0 (Ubuntu 26.04) is what the sibling recipes test.
- Docker, with your user in the `docker` group, and `bash`, `curl`, `python3`, `sha256sum` and `pgrep` on the host.
  `./setup.sh` installs what is missing with apt-get, dnf, pacman or zypper, and asks first.
- About 45 GB of free disk for the model files, plus the engine image: 0.3 GiB (Vulkan) or 8.6 GiB (ROCm).

## Benchmarks

```bash
python3 bench/sparkdash.py --label vulkan --clients 1,2,4,8   # against the running server
bench/sweep.sh bench/plans/readme.txt                         # restart with each configuration, then measure
bench/memory.sh bench/plans/memory-vulkan.txt                 # what each configuration takes on the GPU
bench/quality.sh                                              # what the q8_0 KV cache costs against f16
```

`bench/sparkdash.py` starts sparkDash (`sparkdash:da20ac5`) in a container on the host network, registers this
machine as a local unit and runs the benchmarks through sparkDash's API. Results go to `results/sparkdash/<label>.md`
and `.json`.

## Notes

- Never load with `--load-mode mmap` on this hardware. On Vulkan, a later load in the same boot can fail with
  `Couldn't update BO_VA (-12)` in `dmesg`, and the GPU driver can hang until a reboot. On ROCm, KFD refuses it. The
  recipe reads the weights with `--load-mode none`.
- After many hours of GPU work in the same boot, a large load can fail with `Couldn't update BO_VA (-12)`, or leave
  the server stuck in the kernel. A reboot fixes it.
- Do not start a configuration past the memory plan (`FORCE=1`) on Vulkan. Vulkan fills GTT pages as it first
  touches them, after any allocation check. Near the GTT limit, the kernel then kills host services before anything
  can stop it.

These come from the [Flash-Next](https://github.com/halo-box/Qwen3.8-Flash-Next-Strix-Halo-llama#notes) and
[27B](https://github.com/halo-box/Qwen3.8-27B-Strix-Halo-strix-llama#notes) recipes.

## Repository layout

| Path | Contents |
| --- | --- |
| `setup.sh` | host checks and fixes: GPU, BIOS carve-out, host tools, Docker, kernel, GTT parameters, tuned |
| `start.sh` / `stop.sh` | serve and stop |
| `scripts/config.sh` | every setting, with `.env` and environment overrides |
| `scripts/prepare.sh` | model download and sha256 check, image pull |
| `scripts/host.sh` | finds the gfx1151 (render node, GTT counters) through KFD's topology |
| `tests/check.py` | checks against the running server |
| `tests/host_test.sh` | `scripts/host.sh` against fake topologies, no GPU needed |
| `tests/bootloader_test.sh` | `setup.sh`'s package and kernel parameter steps on each boot loader, in throwaway containers |
| `bench/sparkdash.py`, `bench/sweep.sh`, `bench/memory.sh`, `bench/quality.sh`, `bench/plans/` | speed, memory and quality measurements |

## Credits

[CREDITS.md](CREDITS.md) lists where each file, setting and idea came from. The engine and its images come from
[halo-box/strix-llama.cpp](https://github.com/halo-box/strix-llama.cpp), built on
[llama.cpp](https://github.com/ggml-org/llama.cpp). The model is Qwen's, quantized by [Unsloth](https://unsloth.ai);
the DFlash2 draft is RadixArk's. The benchmark is [sparkDash](https://github.com/MiaAI-Lab/sparkDash). The scripts
come from the [27B](https://github.com/halo-box/Qwen3.8-27B-Strix-Halo-strix-llama) and
[Flash-Next](https://github.com/halo-box/Qwen3.8-Flash-Next-Strix-Halo-llama) recipes.
