# Credits

This recipe is glue around other people's work. Where a file, setting or idea came from:

## Engine

- `media/halo-box.png`: the Halo Box logo, from [halo-box/strix-llama.cpp](https://github.com/halo-box/strix-llama.cpp).
- [halo-box/strix-llama.cpp](https://github.com/halo-box/strix-llama.cpp): the Strix Halo fork of llama.cpp this
  recipe serves with, from its own `server-vulkan` and `server-rocm` images (b13721, master `6f65f2c76`). It includes
  [#343](https://github.com/halo-box/strix-llama.cpp/pull/343) by [Nathanw1014](https://github.com/Nathanw1014) (the
  Qwen4 port, from [ggml-org/llama.cpp#33626](https://github.com/ggml-org/llama.cpp/pull/33626)),
  [#147](https://github.com/halo-box/strix-llama.cpp/pull/147) by [LaurentZuijdwijk](https://github.com/LaurentZuijdwijk)
  (`--spec-n-rs-seq`, recurrent-state rollback for drafts on a hybrid model),
  [#151](https://github.com/halo-box/strix-llama.cpp/pull/151) (`--spec-draft-max-slots`),
  [#345](https://github.com/halo-box/strix-llama.cpp/pull/345) (HIP QSA prefill with a q8_0 cache) and
  [#347](https://github.com/halo-box/strix-llama.cpp/pull/347) (faster HIP decode for Qwen4).
- [ggml-org/llama.cpp](https://github.com/ggml-org/llama.cpp) and [ggml](https://github.com/ggml-org/ggml), by
  Georgi Gerganov and the llama.cpp contributors (MIT): the Qwen4 architecture
  ([#33626](https://github.com/ggml-org/llama.cpp/pull/33626)), the MTP draft
  ([#27739](https://github.com/ggml-org/llama.cpp/pull/27739) by JJJYmmm) and DFlash drafting
  ([#22105](https://github.com/ggml-org/llama.cpp/pull/22105)).

## Model

- [Qwen/Qwen4-35B-A3B](https://huggingface.co/Qwen/Qwen4-35B-A3B), by the Qwen team (Apache 2.0).
- [unsloth/Qwen4-35B-A3B-GGUF](https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF), quantized by [Unsloth](https://unsloth.ai):
  `UD-Q4_K_XL`, the `MTP/mtp-Qwen4-35B-A3B-Q8_0.gguf` draft head, and the vision tower `mmproj-F16.gguf`.
- [RadixArk/Qwen4-35B-A3B-Dflash2](https://huggingface.co/RadixArk/Qwen4-35B-A3B-Dflash2), the DFlash2 draft by
  RadixArk, which declares no license. The recipe downloads a Q8_0 GGUF conversion of it,
  [dzannotti/Qwen4-35B-A3B-DFlash2-GGUF](https://huggingface.co/dzannotti/Qwen4-35B-A3B-DFlash2-GGUF).

## Settings and measurements

- [MiaAI-Lab/sparkDash](https://github.com/MiaAI-Lab/sparkDash) (Apache 2.0): the Decode and Prefill benchmarks behind
  every speed figure. `bench/sparkdash.py` only drives its API; the prompts and the arithmetic are sparkDash's.
- [MiaAI-Lab/Qwen3.8-27B-DGX-Spark-TensorFold](https://github.com/MiaAI-Lab/Qwen3.8-27B-DGX-Spark-TensorFold): the
  sparkDash tables this recipe is compared with (decode at 1 / 2 / 4 / 8 requests, prefill 8k to 128k), eight requests
  with a full window each as the default, and the KV-cache quality check `bench/quality.sh` repeats (KL divergence
  and top-1 agreement against a 16-bit cache, on 4 wikitext-2 and 4 CPython sequences of 4,096 tokens).
- `--no-spec-draft-backend-sampling` comes from [AgentionAI](https://agention.ai)'s model cards, by way of the
  Flash-Next recipe.
- [Nathanw1014/strix-halo-llamacpp](https://github.com/Nathanw1014/strix-halo-llamacpp): ubatch sizing and a quantized
  KV cache at depth.
- [halo-box/Qwen3.8-27B-Strix-Halo-strix-llama](https://github.com/halo-box/Qwen3.8-27B-Strix-Halo-strix-llama), the
  sibling recipe this one is copied from: the `DRAFT` switch, the adaptive drafts, the host package installs in
  `setup.sh`, `bench/quality.sh` and the plans in `bench/plans/`.
- [halo-box/Qwen3.8-Flash-Next-Strix-Halo-llama](https://github.com/halo-box/Qwen3.8-Flash-Next-Strix-Halo-llama), the
  first sibling recipe: every script here starts from its scripts (the memory plan and loading guard, `--load-mode none`,
  `bench/`, `tests/`), and its notes on mmap, CMA-free RAM and Vulkan's first-touch GTT apply unchanged.

## Structure

- [MiaAI-Lab](https://github.com/MiaAI-Lab) ([Mia's AI Lab](https://x.com/MiaAI_lab)), in particular
  [Qwen3.8-Flash-Next-Single-DGX-Spark-TensorFold](https://github.com/MiaAI-Lab/Qwen3.8-Flash-Next-Single-DGX-Spark-TensorFold):
  the shape of this repository and README — one `./start.sh` that prepares, checks, launches, waits and smoke-tests;
  `scripts/config.sh` with `.env` and environment overrides; measured performance and memory tables up front.
- [claudejaune/Qwen3.8-Halogen-Flash-Strix-Halo](https://github.com/claudejaune/Qwen3.8-Halogen-Flash-Strix-Halo):
  `setup.sh` follows its setup.sh (host checks, the GTT kernel parameters, `amd_iommu=off`, the
  `accelerator-performance` tuned profile, one reboot at the end), plus `--ipc=host` and the rule that a `.env` file
  is data, never sourced.
