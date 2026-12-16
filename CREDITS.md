# Credits

This recipe is glue around other people's work. Where a file, setting or idea came from:

## Engine

- `media/halo-box.png`: the Halo Box logo, from [halo-box/strix-llama.cpp](https://github.com/halo-box/strix-llama.cpp).
- [ROCm/hrx-system](https://github.com/ROCm/hrx-system), AMD's HRX runtime and the Loom compiler and server: the
  `hrx-loom` 0.3.0 wheel from PyPI (`loom-serve`, `loom-fetch`, commit `e2c41a7`). Elastic memory, the deployment
  document, `/ready`, `/v1/status` and `/metrics` are its; so is the advice to wait actively for GPU completions
  (`completion_spin_ns`).
- [loom-fun/Qwen4-35B-A3B-UD-Q4_K_XL-loom](https://huggingface.co/loom-fun/Qwen4-35B-A3B-UD-Q4_K_XL-loom), the Loom
  package this recipe serves (its `.loom` programs, `model.json` card and presets), generated with
  [loom-fun/loom-skills](https://github.com/loom-fun/loom-skills). The recipe pins `main` at `da36484`, which has
  [discussion #1](https://huggingface.co/loom-fun/Qwen4-35B-A3B-UD-Q4_K_XL-loom/discussions/1) (16k prefill chunks,
  split chunked gated delta-net, HC split-K 4, following loom-skills `gen_gdn_chunk.py`, llama.cpp's
  `build_delta_net_chunking` and fla's `chunk_gated_delta_rule`) with its fixes,
  [#3](https://huggingface.co/loom-fun/Qwen4-35B-A3B-UD-Q4_K_XL-loom/discussions/3) (64 pending requests),
  [#5](https://huggingface.co/loom-fun/Qwen4-35B-A3B-UD-Q4_K_XL-loom/discussions/5) (screened output and draft heads,
  Anshu Arya) and the hybrid DFlash2 and MTP drafter. The package card credits the rest of its techniques.

## Model

- [Qwen/Qwen4-35B-A3B](https://huggingface.co/Qwen/Qwen4-35B-A3B), by the Qwen team (Apache 2.0).
- [unsloth/Qwen4-35B-A3B-GGUF](https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF) @ `400b911`, quantized by
  [Unsloth](https://unsloth.ai): `UD-Q4_K_XL`, the `MTP/mtp-Qwen4-35B-A3B-Q8_0.gguf` draft head and the vision tower
  `mmproj-BF16.gguf`. The same folder as the strix-llama recipe.
- [loom-fun/Qwen4-35B-A3B-dflash2-GGUF](https://huggingface.co/loom-fun/Qwen4-35B-A3B-dflash2-GGUF) @ `fa5e3c7`: the
  DFlash2 drafter as a Q8_0 GGUF, converted from
  [RadixArk/Qwen4-35B-A3B-Dflash2](https://huggingface.co/RadixArk/Qwen4-35B-A3B-Dflash2) (Apache 2.0).

## Settings and measurements

- [MiaAI-Lab/sparkDash](https://github.com/MiaAI-Lab/sparkDash) (Apache 2.0): the Decode and Prefill benchmarks behind
  the speed tables, run as in the strix-llama recipe. `bench/sparkdash.py` only drives its API.
- loom-skills' `skills/loom-benchmark/scripts/perf.py` (MIT, Loom Fun contributors): the benchmark behind the package
  card and its pull requests. `bench/perf.sh` fetches it at a pinned commit and runs it unchanged.
- [halo-box/Qwen4-35B-A3B-Strix-Halo-strix-llama](https://github.com/halo-box/Qwen4-35B-A3B-Strix-Halo-strix-llama), the
  sibling recipe this one is copied from: `setup.sh`, `scripts/host.sh`, the memory ceiling, `tests/`, `bench/sweep.sh`
  and the plans. Its notes on GTT, CMA-free RAM and long uptimes apply unchanged.

## Structure

- [MiaAI-Lab](https://github.com/MiaAI-Lab) ([Mia's AI Lab](https://x.com/MiaAI_lab)), in particular
  [Qwen3.8-Flash-Next-Single-DGX-Spark-TensorFold](https://github.com/MiaAI-Lab/Qwen3.8-Flash-Next-Single-DGX-Spark-TensorFold):
  the shape of this repository and README — one `./start.sh` that prepares, checks, launches, waits and smoke-tests;
  `scripts/config.sh` with `.env` and environment overrides; measured performance and memory tables up front.
- [claudejaune/Qwen3.8-Halogen-Flash-Strix-Halo](https://github.com/claudejaune/Qwen3.8-Halogen-Flash-Strix-Halo):
  `setup.sh` follows its setup.sh (host checks, the GTT kernel parameters, `amd_iommu=off`, the
  `accelerator-performance` tuned profile, one reboot at the end), and the rule that a `.env` file is data, never
  sourced.
