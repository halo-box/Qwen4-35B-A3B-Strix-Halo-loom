<p align="center"><img src="media/halo-box.png" alt="Halo Box" width="220"></p>

<h1 align="center">Qwen4-35B-A3B on AMD Strix Halo, with Loom</h1>

This recipe serves Qwen4-35B-A3B (MoE, 35B total, 3B active per token) from one 128 GB AMD Strix Halo through an
OpenAI-compatible API, with AMD's [Loom](https://github.com/ROCm/hrx-system) compiler and server. It serves the [loom-fun Loom package](https://huggingface.co/loom-fun/Qwen4-35B-A3B-UD-Q4_K_XL-loom) for
unsloth's unmodified UD-Q4_K_XL GGUF, with the MTP head and the vision tower. Several requests run at once, each with
its own window. The scripts come from the
[strix-llama recipe](https://github.com/halo-box/Qwen4-35B-A3B-Strix-Halo-strix-llama).

> **Status: partly measured, on a draft package revision.** The recipe pins
> [discussion #1](https://huggingface.co/loom-fun/Qwen4-35B-A3B-UD-Q4_K_XL-loom/discussions/1) of the package
> (faster prefill), which is a draft: its correctness gates have not run, and one tool-call check fails on it (see
> [Open work](#open-work)). Set `REVISION` to the package's `main` until it is merged. Speed is measured at the
> defaults; the sweeps and the memory table are open.

## At a glance

sparkDash, one sweep, the defaults below.

| | |
| --- | ---: |
| Requests at once, each with a 262,144-token window | 8 measured; as many as memory admits |
| Decode, one request (prose / code) | 85.8 / 133.1 tok/s |
| Decode, 8 requests together (prose / code) | 228.1 / 251.7 tok/s |
| Prefill, 32k / 128k-token prompt | 3,972 / 3,748 tok/s |
| GPU memory, once loaded | 45.4 GiB, growing with use |

## Quick start

You need a Strix Halo with 128 GB, Linux with glibc 2.39 or newer (Ubuntu 24.04, Fedora 40) and a systemd user
session, Python 3.12 or newer or [uv](https://docs.astral.sh/uv/), and about 40 GB of free disk. Docker is needed only
for the sparkDash benchmark.

```bash
git clone https://github.com/halo-box/Qwen4-35B-A3B-Strix-Halo-loom.git
cd Qwen4-35B-A3B-Strix-Halo-loom
./setup.sh      # checks the host and offers to fix it; kernel parameter changes need a reboot
./start.sh
```

The first start installs `hrx-loom` 0.3.0 from PyPI into `.venv`, downloads unsloth's files (about 36.4 GiB into
`~/models/qwen4-35b-a3b`, the strix-llama recipe's folder, so a machine that has that recipe downloads only the
0.9 GiB BF16 vision tower), checks each against Hugging Face's sha256, and installs the Loom package into
`~/models/qwen4-35b-a3b-loom` with `loom-fetch`. The package's weights are hardlinks to the downloaded files. Then
`loom-serve` compiles the programs for the GPU (about 25 s, on every start), reads the weights on the first request and
answers a smoke test. `start.sh` prints `Qwen4-35B-A3B is now LIVE on http://127.0.0.1:8080/v1`, about 40 s after
it starts once the files are there.

## Using the server

```bash
curl -s http://127.0.0.1:8080/v1/chat/completions -H 'Content-Type: application/json' -d '{
  "model": "Qwen4-35B-A3B",
  "messages": [{"role": "user", "content": "Write a Python fibonacci function."}],
  "max_tokens": 2000
}'
```

Any OpenAI client works with `base_url="http://127.0.0.1:8080/v1"` and the model `Qwen4-35B-A3B`. Loom
requires the `model` field. Streaming, tool calls and images work: the `vision-mtp` preset loads the BF16 vision
tower, and images go in as OpenAI `image_url` parts (up to 4 a conversation, 4096 × 4096 pixels each, 1,024 image
tokens each by default). Thinking text comes
back as `reasoning_content`. **Thinking is off by default** here (Loom 0.3.0 reports `default_reasoning_level:
none`), despite the package card: send `"chat_template_kwargs": {"enable_thinking": true}`, or
`reasoning_effort` (`low`, `medium`, `high` or `xhigh`), to turn it on. The server samples with the model card's thinking-mode
values (temperature 1.0, top-p 0.95, top-k 20) unless a request sets its own. A request without `max_tokens` may
write up to 65,536 tokens, and its prompt plus that must fit the window, or it is refused with HTTP 400.

```bash
./start.sh restart                            # after changing a setting
./start.sh --print                            # print the deployment document and the loom-serve command, and exit
./stop.sh                                     # stop the server; it finishes the GPU work it accepted first
journalctl --user -u qwen4-35b-a3b-loom -f    # server log
systemctl --user status qwen4-35b-a3b-loom
```

### Running as a service

`loom-serve` runs as the systemd user unit `qwen4-35b-a3b-loom` (a transient unit from `systemd-run`, with no memlock
limit), so it keeps running when the terminal closes. It stops when you log out unless lingering is on:
`sudo loginctl enable-linger $USER`. The unit is not started at boot; run `./start.sh` from a unit or a timer of your
own for that.

### Ports and serving other machines

| Port | What | Listens on | Set with |
| --- | --- | --- | --- |
| 8080/tcp | the API (`/v1`), `/dashboard/`, `/metrics`, `/ready`, `/v1/status` | `127.0.0.1` | `PORT`, `HOST` |
| 5555/tcp | sparkDash, only while `bench/sparkdash.py` runs | `127.0.0.1` | nothing to set |

`loom-serve` has no API key. Anyone who can reach the port can use the model and its admin routes
(`/v1/models/register`, `/v1/models/drain` and others). Keep `HOST` on loopback and put a reverse proxy with
authentication in front of it to serve other machines. `start.sh` warns when `HOST` is anything else. The process
runs on the host, not in Docker, so ufw and firewalld rules apply to it.

### Dashboard and metrics

`http://127.0.0.1:8080/dashboard/` is the server's own live view. `/metrics` serves Prometheus counters
(`loom_serve_*`: requests, tokens, queue, latency). `/v1/status` shows the model's state and, if it failed to compile,
why.

## Context windows

The model's native window is 1,048,576 tokens. Loom does not reserve a window per request: it commits memory as
requests grow and answers HTTP 503 when the budget is full. So a 1M window costs nothing until a request uses it, and
the number of requests at once is limited by memory, not by a slot count. `CONTEXT_PER_SLOT` (default 262,144, as in
the strix-llama recipe) is only the largest a single request may grow to. `CONTEXT_PER_SLOT=1048576 ./start.sh
restart` allows the full window.

The package card's own estimate: 32.6 GiB with the first request, 38.7 GiB with one request at 256k, 47.4 GiB at
512k, about 56 GiB at 1M. `bench/plans/memory.txt` measures several requests at once.

## Performance

`bench/plans/readme.txt`: sparkDash (`sparkdash:da20ac5`) with the settings of Mia's Qwen3.8 recipes, as in the
strix-llama recipe. Loom 0.3.0, the package at the PR revision `6ad1416`, 262k windows, MTP depth 3, no limit on
requests at once. Decode is the median of three runs; aggregate is all requests together.

| Concurrent requests | Prose, aggregate | Prose, per request | Code, aggregate | Code, per request |
| ---: | ---: | ---: | ---: | ---: |
| 1 | 85.8 tok/s | 85.8 tok/s | 133.1 tok/s | 133.1 tok/s |
| 2 | 132.5 tok/s | 67.1 tok/s | 190.1 tok/s | 96.4 tok/s |
| 4 | 203.7 tok/s | 52.2 tok/s | 256.4 tok/s | 67.9 tok/s |
| 8 | 228.1 tok/s | 29.0 tok/s | 251.7 tok/s | 32.4 tok/s |

| Prompt tokens | Prefill | Time to first token |
| ---: | ---: | ---: |
| 8,240 | 4,116 tok/s | 2.10 s |
| 32,821 | 3,972 tok/s | 8.36 s |
| 131,119 | 3,748 tok/s | 35.08 s |

Loom returns no server-side prompt timings, so sparkDash measures prefill from the time to the first token, which
also counts the request's overhead.

`bench/perf.sh` runs the package card's own benchmark (loom-skills `perf.py`, `--seed 7 --long`, thinking off, one
session), as in the PR. Both runs here use the PR's package (`6ad1416`), the same programs the PR measured; the second
ran straight after a sparkDash sweep. Run 1 used one repeat per row, run 2 perf.py's five. The last column is the
figure the PR reports.

| tok/s | Run 1 | Run 2 | Reported in discussion #1 |
| --- | ---: | ---: | ---: |
| Prefill, 8k / 16k / 32k | 3,913 / 4,087 / 4,086 | 3,727 / 3,884 / 3,907 | 4,099 / 4,088 / 4,124 |
| Decode at 32k (MTP, acceptance 61%) | 89.7 | 89.8 | 90.1 |

## Configuration

Settings live in [`scripts/config.sh`](scripts/config.sh). Override them in the environment (`DRAFT_N=2 ./start.sh`)
or in a `.env` file next to `start.sh`. `start.sh` reads `.env` as `KEY=value` lines and never runs it. Arguments
after `--` go to `loom-serve` last (`./start.sh restart -- --heartbeat_ms=0`).

| Variable | Default | Meaning |
| --- | --- | --- |
| `REVISION` | `6ad1416…` (discussion #1) | the package's commit on Hugging Face; set it to `main`'s once the PR is merged |
| `PACKAGE` / `PRESET` | `loom-fun/Qwen4-35B-A3B-UD-Q4_K_XL-loom` / `vision-mtp` | the Loom package and its preset |
| `LOOM_VERSION` | `0.3.0` | `hrx-loom` from PyPI, installed into `.venv` |
| `GGUF_DIR` | `~/models/qwen4-35b-a3b` | unsloth's files, shared with the strix-llama recipe |
| `MODEL_DIR` | `~/models/qwen4-35b-a3b-loom` | the installed package |
| `HOST` / `PORT` | `127.0.0.1` / `8080` | there is no API key: see [Ports](#ports-and-serving-other-machines) |
| `SERVED_NAME` | `Qwen4-35B-A3B` | the model name requests use |
| `CONTEXT_PER_SLOT` | `262144` | tokens one request may use, prompt and reply, a multiple of 64 up to 1,048,576 |
| `PARALLEL` | empty | empty: as many requests at once as memory admits; 1 to 4: at most that many (more do not compile, see [Open work](#open-work)) |
| `DRAFT_N` | `3` | MTP draft depth; 0 turns drafting off |
| `MAX_TOKENS` | the preset's (65536) | the reply limit for a request that sets none |
| `DEVICE` | `amdgpu://?completion_spin_ns=4294967295` | the HAL device; the query makes the server wait actively for the GPU, as the card measures (one CPU core busy while the GPU works) |
| `WORKERS` | `8` | CPU workers for compiling, scheduling and images |
| `UNIT` | `qwen4-35b-a3b-loom` | the systemd user unit |

### Loom's own settings

These go into the deployment document or onto `loom-serve`'s command line. Empty, the default, keeps the preset's
value or Loom's own. `bench/plans/scheduling.txt` measures them.

| Variable | Default | Meaning |
| --- | --- | --- |
| `PREFILL_CAPACITY` | preset: 16384 | tokens admitted to one prefill submission, shared by all requests, up to 32,768. The PR raised it from 4096; 8192 trips an hrx-loom 0.3.0 scheduler error |
| `CONTINUATION_EPOCHS` | preset: 2 | decode epochs the GPU runs per scheduling turn without the host, 1 or 2 (2 needs drafting) |
| `ADMISSION_OVERTAKES` | Loom: `ROWS` | how many smaller requests may start ahead of an oldest request that does not fit yet; 0 is first come, first served |
| `ROWS` | preset: 4 | rows allocated at load; the server adds more as requests arrive |
| `CHECKPOINT_CAPACITY` | preset: 4 | pinned slots for `/v1/checkpoints` |
| `PREFIX_CACHE_CAPACITY` | Loom: automatic | shared prompt prefixes kept for reuse; 0 turns the prefix cache off |
| `SESSION_CACHE_CAPACITY` | Loom: automatic | idle conversations kept so a follow-up continues without prefill; 0 turns it off |
| `CACHE_TARGET_BYTES` | Loom: 2 GiB | soft size of the two caches above, in bytes |
| `PENDING_REQUESTS` | Loom: 32 | requests that may wait in the queue; past that, HTTP 503 |
| `WAIT_MODE` | Loom: `active` | `blocking` waits for the GPU without spinning a CPU core |
| `POOL_BACKING` | Loom: `elastic` | `fixed` commits the memory at load instead of as requests grow |
| `MEMORY_PREWARM` | Loom: 0 | memory acquired when the pool starts, such as `40gib` |
| `PARAMETER_MODE` | Loom: `file` | how the weights are read: `file` or `direct` |

### What `start.sh` does

1. `scripts/prepare.sh` installs `hrx-loom`, downloads any missing model file and installs the package for
   `REVISION`. Each step is skipped when it is done already.
2. It works out the memory budget and writes the deployment document (`.local/serve.json`): the served name, the
   preset and the settings above.
3. It refuses to start while another `loom-serve` or `llama-server` runs or GTT is in use, then starts the unit with
   `--memory_bytes` set to the budget.
4. It waits for the programs to compile, and shows the compiler's error if they do not.
5. One chat completion loads the weights and serves as the smoke test. The load is stopped if the host's usable memory
   drops under 4 GiB. Then the LIVE message appears.

The budget is the strix-llama recipe's ceiling: the smallest of the GTT limit minus 2 GiB, `MemTotal` minus 10 GiB,
and `MemTotal` minus `CmaFree` minus 6 GiB. Loom does not pass it: a request that would answers HTTP 503.

## Open work

- **The pull request.** [Discussion #1](https://huggingface.co/loom-fun/Qwen4-35B-A3B-UD-Q4_K_XL-loom/discussions/1)
  is a draft until its `gates.sh` run passes. Here, `tests/check.py`'s tool call (`"What's the weather in Lisbon?"`,
  `tool_choice: required`, temperature 0) fails on it with HTTP 500: the model writes `<tool_call>` twice and
  Loom's parser refuses the reply (`generated tool call expected '<function='`). The same request passes on the
  package's `main` (`c69b59d`). Other prompts with tools pass on both. The PR notes that greedy output diverges from
  `main` after about 10 tokens; this is one such divergence, and the parser does not tolerate it.
- **More than 4 requests with `max_sessions`.** With `max_sessions` above 4 (with or without drafts), the package's
  `head_q6_k_wmma_m32` kernel fails to compile for RDNA 3.5 (`branch lowering constraint 'masked_region_exits_by_cfg'
  is not satisfied`), on `main` too. Without `max_sessions` the server grows past 4 requests by itself, and 8 at once
  are measured. `PARALLEL` is limited to 1 to 4 for that reason.
- **Measurements.** `bench/plans/draft.txt`, `prefill.txt`, `slots.txt`, `window.txt` and `scheduling.txt` with `bench/sweep.sh`,
  `bench/memory.sh bench/plans/memory.txt`, and `tests/check.py --window --long 8`.
- **Thinking off by default.** The package card says thinking is on by default; Loom 0.3.0 serves it off unless the
  request asks. sparkDash asks explicitly (`enable_thinking`), so the prose rows above ran with thinking on.
- **Compiling on every start.** `loom-serve` 0.3.0 keeps no compile cache on disk, so each start spends about 25 s
  compiling.

## Checks

```bash
python3 tests/check.py              # chat, streaming, tool call, image, a prompt the size of the window refused
python3 tests/check.py --window     # also a request that fills the window exactly
python3 tests/check.py --long 8     # also 8 requests at once, each with 3/4 of a window (hours)
tests/host_test.sh                  # GPU detection against fake KFD topologies, no GPU needed
tests/bootloader_test.sh            # setup.sh's package and kernel parameter steps on each boot loader, in containers
```

On the PR revision, every check except the tool call passes (see [Open work](#open-work)).

## Requirements

- Any Strix Halo (Ryzen AI Max, gfx1151), from any vendor, with 128 GB. The package card says 64 GB fits one request
  of about 850k tokens; that is not tested here.
- The BIOS UMA or dedicated graphics memory set to its minimum, GTT raised to `MemTotal` minus 10 GiB
  (`ttm.pages_limit`, `amdgpu.gttsize`) and `amd_iommu=off`. `./setup.sh` works out the values and asks before it
  adds them.
- Linux with the amdgpu driver and glibc 2.39 or newer. Kernel 7.0 (Ubuntu 26.04) is what this recipe is measured on.
  No ROCm install is needed.
- A systemd user session, Python 3.12 or newer with `venv` (or uv), and `bash`, `curl`, `python3`, `sha256sum` and
  `pgrep`. Docker, with your user in the `docker` group, for `bench/sparkdash.py` and `tests/bootloader_test.sh`.
- About 40 GB of free disk for the model files (none more if the strix-llama recipe's files are there), and 0.2 GB
  for the SDK.

## Benchmarks

```bash
python3 bench/sparkdash.py --label loom --clients 1,2,4,8   # against the running server
bench/perf.sh mylabel                                       # the package card's own benchmark
bench/sweep.sh bench/plans/readme.txt                       # restart with each configuration, then measure
bench/memory.sh bench/plans/memory.txt                      # peak GPU memory with requests of each size at once
```

`bench/sparkdash.py` starts sparkDash in a container on the host network and drives its benchmarks. Results go to
`results/sparkdash/<label>.md` and `.json`. `bench/perf.sh` fetches loom-skills at a pinned commit into `bench/data`
and runs its `perf.py` unchanged. Results go to `results/perf/`.

## Notes

- After many hours of GPU work in the same boot, a large load can fail with `Couldn't update BO_VA (-12)` in
  `dmesg`. A reboot fixes it. This comes from the strix-llama recipes and is not seen with Loom yet.
- `stop.sh` waits for the GPU work the server accepted, for up to 60 s (`STOP_TIMEOUT`), before systemd kills it.

## Repository layout

| Path | Contents |
| --- | --- |
| `setup.sh` | host checks and fixes: GPU, BIOS carve-out, host tools, the Loom SDK's needs, Docker, kernel, GTT parameters, tuned |
| `start.sh` / `stop.sh` | serve and stop |
| `scripts/config.sh` | every setting, with `.env` and environment overrides |
| `scripts/prepare.sh` | the SDK, the model download and sha256 check, the package install |
| `scripts/host.sh` | finds the gfx1151 (render node, GTT counters) through KFD's topology |
| `tests/check.py` | checks against the running server |
| `tests/host_test.sh` | `scripts/host.sh` against fake topologies, no GPU needed |
| `tests/bootloader_test.sh` | `setup.sh`'s package and kernel parameter steps on each boot loader, in throwaway containers |
| `bench/sparkdash.py`, `bench/perf.sh`, `bench/sweep.sh`, `bench/memory.sh`, `bench/plans/` | speed and memory measurements |

## Credits

[CREDITS.md](CREDITS.md) lists where each file, setting and idea came from. Loom is AMD's
([ROCm/hrx-system](https://github.com/ROCm/hrx-system)); the package is loom-fun's, made with
[loom-skills](https://github.com/loom-fun/loom-skills). The model is Qwen's, quantized by
[Unsloth](https://unsloth.ai). The benchmark is [sparkDash](https://github.com/MiaAI-Lab/sparkDash). The scripts come
from the [strix-llama recipe](https://github.com/halo-box/Qwen4-35B-A3B-Strix-Halo-strix-llama).
