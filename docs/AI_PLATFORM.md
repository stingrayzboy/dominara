# Local AI platform: architecture decisions

**Status: the `ai-server` and `ai-client` modules are in place on this branch; hardware validation is in progress.** `ai-server` runs the pinned local inference runtime (Ollama) with a 32,768-token context, one request slot (a second client waits) and a 30-minute keep-alive, reachable on the private network (port 11434) with no login of its own. `ai-client` runs Open WebUI and is pointed at it. Neither is enabled by default. There is no API gateway: the network boundary (home LAN, or Tailscale for remote access) is the trust boundary, and the API is HTTP, not encrypted. Hardware and runtime measurements remain experimental evidence, not broad product validation. The architecture decisions below still describe future work where marked. If this file disagrees with the code, the code wins; fix this file.

**The idea.** Your server runs the AI. Your AI understands your server. You decide what your AI is allowed to do. Two separate applications share replaceable
infrastructure: a **Homelab Copilot** (knows the server) and a **Personal AI** (a private general assistant). Both are optional, and the project is fully functional with no AI module installed. **Inference and AI data stay on the user's machine.** Runtime/model downloads may use the internet only after the person reviews and approves the version, source, size and license. No hosted inference, external AI API, telemetry, or cloud fallback is in scope.

## How claims are labelled

| Label | Meaning |
|---|---|
| **Implemented** | the code exists and its tests pass |
| **Simulated** | covered by a made-up machine in `tests/fixtures/machines/ai-*`, not a real computer |
| **Experimentally validated** | run once on real hardware, with the result written down |
| **Physically verified** | repeated on real hardware, with the measurements published |

Right now: the hardware assessment (decision 8) and manifest fields (decision 9) are **implemented**, and their machines are **simulated**. Phase 1 passed repository CI and one real-host inference check; checks on other machines are still outstanding. See **Phase 1 hardware check** and **Runtime spike** below. Neither establishes broad support across machines or workloads.

## Decisions

### 1. Modules, and what depends on what
Every deployable part is an ordinary module (manifest, units, data paths, health, removal that keeps data). Today there are two:

```
ai-server   Ollama on port 11434 (models, internal network)
ai-client   Open WebUI on port 8080 (chat page, conversation history)

OpenCode / any OpenAI-compatible client ---> ai-server:11434/v1
ai-client -------------------------------> AI_SERVER_URL (this machine or another)
```

`ai-client` does **not** require `ai-server`: it can be installed on a thin client and pointed at a server on another machine. A preset that ticks both is only a shortcut on the review screen; each module stays visible and editable. Not built until something needs it: `ai-knowledge` (documents and retrieval) and `ai-agent`. `ai-external-providers` is outside the current local-only scope and needs a new product decision before it is considered. Names are provisional until modules exist.

### 2. Modules are the selections
"AI Server" and "AI Client" are the two modules, not hidden deployments. The person sees and can change every selection before approval. No hidden service, download, account, timer or open port.

### 3. Who owns the models
Models live under `ai-server`'s data path, so removing `ai-client` never removes a model, and removing `ai-server` keeps them unless the person deletes the data (same rule as every module).
Downloads are shown first (source, version, license, size and estimated memory) and need a yes. Pin selected artifacts by digest where the source supports it. Downloading is a setup/update action, never an inference-time dependency.

### 4. The AI server API and its clients
One provider-neutral, OpenAI-style API: the runtime's own endpoint on port 11434. It has **no login of its own**, so every device that can reach the port can use the models (and delete them). The owner's network boundary - the home LAN, or Tailscale for a remote device - is therefore the trust boundary, and the API is plain HTTP. Never forward the port through a router. `ai-client` keeps conversations in its own data folder and reaches the server through `AI_SERVER_URL`; OpenCode and other clients run on their own devices and keep repositories there.

**The AI runtime has no outbound access**: it is on an `Internal=true` network, so inference, prompts and responses stay local. The chat interface is on an ordinary bridge network because it may need to reach a server on another machine; it needs no internet access, and its update check is off. Only the explicit reviewed model download uses the internet, from the host. If the model is missing or busy, the server returns a clear error; it never contacts a hosted service. Internet providers are out of scope for this phase.

**Current status:** there is no gateway, no per-client credential registry and no workspace identity in the server API. The only AI secret is Open WebUI's session key. The two-workspace (Copilot/Personal) separation described in decisions 5 and 6 remains future work for the interface phases.

### 5. Security is code, not a prompt
Permission stages: **OBSERVE** (read-only, allowlisted, redacted; the default), **PLAN** (a structured plan that changes nothing), **EXECUTE** (off by default; only after an approval bound to the exact operation,
target and parameters, with expiry, and preconditions checked again at that moment). No arbitrary shell, `sudo`, Podman socket or filesystem access, and no secrets, are ever given to a model.
EXECUTE waits for the authorization, audit and plan work (#60, #61, #63).

### 6. The two workspaces are walls
Personal AI cannot reach the Copilot's tools or any server secret. The Copilot cannot read Personal AI's documents unless the person shares a chosen source. Anything retrieved from a document
is untrusted text: it can never grant a permission or override a policy.

### 7. Resource budget
The AI server is meant to use the machine it is on: `ai-server` deliberately sets **no memory or CPU limit**, runs a 32,768-token context with one request slot, keeps the model loaded for 30 minutes idle with `OLLAMA_KEEP_ALIVE=30m`, and halves the KV cache with `OLLAMA_KV_CACHE_TYPE=q8_0`. That can use many GB; the owner can lower the context in `quadlet/ai-runtime.container` if other services suffer. Every extra parallel slot allocates its own KV cache: on the 8 GiB RTX 3060 Ti, two 32k slots spilled 6 of 37 layers to CPU, while one slot kept all 37 layers on the GPU (about 5.3 GiB VRAM). A second client waits for the first request. The hardware assessment still keeps a reserve when it *advises* (`HS_AI_RESERVE_MB`, default 6 GB), because that is what should be left for the system and other services while a model runs. The spike below fit a 4B Q4 model on an 8 GiB NVIDIA card at one request and 2,048-token context; the 32k one-slot check below measured that larger default.

### 8. Is this computer a good place for AI? (advice, never a block)
The existing hardware probe reads the machine; its optional `--ai` mode (`lib/ai.sh`) uses the same facts to say whether AI makes sense here, and **if it does not, why, and what to buy first**.
- **It never blocks.** The assessment has no `refuse` level and no `drop:` effect. A weak machine gets a clear warning and an offer to skip; if the person insists, the modules install. This is tested for every saved machine.
- **It explains.** Total and currently available memory, current free NVIDIA video memory, free disk, virtual machine or not, each with its reason. Current availability can change while the system is running.
- **It says what to buy first, when the machine can be upgraded.** A tower or server case: a graphics card in a free full-length slot comes first, then memory in free slots (with the board's maximum); with
  no free slot, memory comes first. A small case: memory only. A laptop: another computer. A virtual machine: more memory, or the real computer.
- **It never guesses.** Memory slots and PCI Express slots need administrator rights to read; without them they are `unknown` and the advice says so and names no first purchase.
- **Only NVIDIA counts as speeding AI up** because it is the one maker verified in this project. Other graphics are reported but treated as processor-only.
- **The sizes are planning estimates, not measurements** (4-bit models: about 3B parameters 2.5 GB, 8B 6 GB, 14B 10.5 GB, 32B 20.5 GB, plus a 1.5 GB allowance for one request). Longer context, concurrent requests, runtime overhead and other workloads can require more. Real fit and speed need a real run.

New probe facts (all read-only): `MEM_AVAILABLE_MB`, `CHASSIS` (tower, compact, laptop, server, vm, unknown), `GPU_VRAM_MB`, `NVIDIA_VRAM_MB`, `NVIDIA_VRAM_FREE_MB`, `RAM_SLOTS_FREE`, `RAM_MAX_GB`, `PCIE_X16_FREE`.

### 9. What a module can say about what it needs
Optional manifest keys, read and validated by `lib/modules.sh`: `DISK_MB` (whole number), `VRAM_MB` (whole number) and `GPU` (`none`, `optional`, `required`). The AI modules declare estimates in these fields. They are not yet compared with probe results on an install review screen; the hardware assessment remains advice and does not block installation.

### 10. MCP is an interface
MCP exposes approved capabilities to agents; it does not host models, own the lifecycle or grant permission. The existing lifecycle engine stays the only way anything is installed, changed or removed.
There is no MCP code in this repository yet. See [MCP next steps](MCP_NEXT_STEPS.md)
for implementation choices, a first read-only milestone and the conditions for assisted repairs.

## Runtime spike

Run once on the user's server, 2026-12-14. The machine was already running the latest public installer release (v3.3.2); no Dominara update or existing service change was needed. The spike used rootless Podman 5.7.0, NVIDIA CDI, a Ryzen 7 5800X (8 cores/16 threads), 15 GiB RAM and an RTX 3060 Ti (8 GiB VRAM). Existing services remained healthy. Each inference container had no network, a 6 GiB memory limit, four CPU cores, one request at a time and 2,048-token context.

Both runtimes used the same Qwen3-4B Q4_K_M GGUF model (2.32 GiB, Apache-2.0, SHA-256 `7485fe6f11af29433bc51cab58009521f205840f5b4ae3a32fa7f92e8534fdf5`) from the [official Qwen model repository](https://huggingface.co/Qwen/Qwen3-4B-GGUF). Request: the same short backup-restore question, temperature 0, max 128 generated tokens. Results are a smoke comparison, not a quality or broad performance benchmark.

| Runtime | Tested artifact | Cold start | Warm generation | Notes |
|---|---|---:|---:|---|
| Ollama 0.40.22 | `docker.io/ollama/ollama:latest`, digest `sha256:427a038b83452dcc780021326c41efad71d50a025602bb2afa61d7551948a3fd` | First request: 57.6 s (30.2 s load, 26.4 s first prompt evaluation) | 120.99 tokens/s, 1.08 s for 128 tokens | 100% GPU; reported 2.9 GiB model footprint. Must set `OLLAMA_NO_CLOUD=1`; without it the runtime attempted cloud metadata lookups even though the network was disconnected. |
| llama.cpp server 1.1.1-dev (`0f8f3d7b9`) | `ghcr.io/ggml-org/llama.cpp:server-cuda`, digest `sha256:c08cc993e430f6da8ee37d1ecea616d1228ad2bcda4aea025cf723dbe1e88348` | Model ready in about 3.3 s | 120.8 and 121.6 tokens/s, 1.10 and 1.07 s for 128 tokens | Direct GGUF load; server exposes OpenAI-compatible routes. The tested tag was a development build, so production must use and pin a supported release. |

**What this tells us:** generation speed was effectively tied on this card. The spike's llama.cpp image started faster and was smaller, but it was a development build. The project instead pins the tested Ollama artifact to version `0.40.22` by digest and imports the reviewed GGUF locally; the larger image and slower first request are accepted for a versioned runtime with a tested model-import path. `OLLAMA_NO_CLOUD=1` is set, and the runtime has an internal-only Podman network. This remains experimental, not a broad support commitment. Peak host memory availability fell to about 6.6 GiB during the Ollama run; the memory estimate remains important. The artifacts and containers were removed afterward; disk returned to 51 GiB free and all pre-existing services remained healthy.

## Using the AI modules

The AI modules are opt-in and are not part of the default service list.

```bash
dominara add ai-server                   # Ollama + its internal network, API on port 11434
dominara exec ai-server list                      # reviewed catalog + live Ollama and Hugging Face models
dominara exec ai-server list qwen3.5              # search the live listings
dominara exec ai-server list --offline            # reviewed catalog only (contacts nothing)
dominara exec ai-server install qwen3.5-9b-q4km   # review, download, checksum-check, import and activate
dominara exec ai-server install qwen3.5:9b        # or a live Ollama library tag
dominara exec ai-server install owner/repo        # or a live Hugging Face GGUF (Q4_K_M chosen)
dominara exec ai-server use qwen3-4b-q4km         # switch the active model to one already installed
dominara exec ai-server check                     # one real completion, without printing the prompt

dominara add ai-client                   # Open WebUI on port 8080, pointed at this machine's server
```

`dominara exec MODULE COMMAND` is the front end for a module's own scripts: `scripts/exec.sh` dispatches to `scripts/MODULE.sh` (today `ai-server.sh`, which runs `ai-model.sh`, `ai-check.sh` or `ai-gpu.sh`).

- **Model catalog and live listings:** `modules/ai-server/models.conf` is the reviewed list: each line pins the Hugging Face repository, commit revision, filename, SHA-256, licence, download size and planning memory for one model. It currently offers `qwen3-4b-q4km` (small default), `qwen3.5-9b-q4km`, `qwen3-8b-q4km` and `qwen2.5-coder-7b-instruct-q4km`. `list` reads this file, then (unless `--offline` is given) fetches live listings at that moment: the Ollama library page/search (with capabilities and available tags) and the Hugging Face API for GGUF models sorted by downloads, with `--offline` or `list <query>` controlling it. Live listings are informational and not pre-reviewed; network or response failures are reported and skipped so the catalog and installed list still print. `scripts/ai-live.py` parses the saved responses offline; only `curl` contacts the two public sites.
- **Installing catalog and live models:** `install` accepts a reviewed catalog ID, an Ollama library reference (`name` or `name:tag`), or a Hugging Face GGUF (`owner/repo`, `owner/repo/FILE.gguf`, optionally a subfolder path). Every path prints source, revision/digest, licence where known, size and checksum or manifest metadata, then asks for confirmation at the terminal. Catalog models download the pinned file to `~/homeserver/appdata/ai/models`, verify its SHA-256 on the host, import it into Ollama and record the ID in `~/homeserver/appdata/ai-config/code/active-model`. Hugging Face models resolve the current `main` commit once, pin that 40-character revision and the selected single-file GGUF's LFS SHA-256 (refusing split files, vision projectors and files without an LFS digest), download host-side, verify, import under a neutral `hf-<owner>-<file>` ID and activate. Ollama library models resolve the registry manifest for size and digest, then pull into the shared model store using a temporary host-side container running the pinned Ollama image (the runtime's own network stays internal), and activate the reference. A failed pull leaves the previous active model unchanged. `use <model-id>` changes the active model to one already installed. `dominara exec ai-server check` tests the active model unless an ID is given.
- **From Open WebUI:** open `http://<server>:8080`, create the first account (it is the administrator) and pick any installed model (for example `qwen3.5-9b-q4km`).
- **From OpenCode on another device:** provider base URL `http://<server>:11434/v1`, any API key string, model the active ID (`dominara exec ai-server list` shows it). The repository and tools stay on that device. The `ai-config` unit also serves that config: `curl -fsSL http://<server>:11435/opencode.json -o opencode.json`; it reads the active model file on each request, declares that model (named as the catalog names it) with the 32k context limit, selects it as OpenCode's default, and sets `reasoning_effort: none`, because Ollama's OpenAI endpoint otherwise leaves Qwen3 thinking on and short replies spend their output budget on hidden reasoning.
- **Upgrading from an earlier test install:** if the runtime still lists a model under an old product-prefixed name such as `dominara-qwen3-4b-q4km`, run `dominara exec ai-server install <model-id>` once; an existing verified GGUF file is reused and the neutral model ID is registered as active. `dominara exec ai-server check` should then pass.
- **A server on another machine:** set `AI_SERVER_URL=http://<server-address>:11434` in the settings, then run `dominara apply`. `EXPOSE_AI_SERVER=lan` (the default) is what makes it reachable.
- **`EXPOSE_AI_SERVER=localhost`:** this binds the API to `127.0.0.1` for host-side clients only. The containerized Open WebUI reaches the API through `host.containers.internal`, which cannot reach a port published only on loopback, so keep `lan` or `tailscale` when Open WebUI is used.
- **No authentication:** the API is open to anything that can reach port 11434. Keep it on the home LAN or Tailscale, never on the public internet. Open WebUI has its own login; the model API does not.
- **One session at a time:** the runtime has one slot so all layers fit on an 8 GiB GPU with the full 32k context. Open WebUI and OpenCode share it; while one request runs, the other waits.

## Phase 1 hardware check

This is the record of the 2026-12-14 run, when a gateway was still part of the stack. Validated once on `gamingrig` (Ryzen 7 5800X, 15 GiB RAM, RTX 3060 Ti with 8 GiB VRAM) on 2026-12-14 using a separate `~/dominara-phase1` checkout. The pinned Qwen3-4B Q4_K_M download passed its SHA-256 check and imported successfully. After explicit NVIDIA CDI opt-in, Ollama reported the model at **100% GPU** with a 2.9 GiB model allocation and 2,048-token context. Both AI containers were healthy; Podman reported the AI network `Internal=true`; the existing containers remained running (10 reported healthy; two have no health check). A warm request through `scripts/ai-check.sh` returned a non-empty completion in **5.40 seconds**. About 11 GiB RAM remained available; GPU temperature was 54°C after the request. The smoke check asks Ollama for `reasoning_effort: none`; Qwen3 otherwise spent its small output budget on thinking and returned no visible answer. The host had internet access for the approved model download, so this validates network isolation of the AI containers and local inference, not a physically disconnected host. These are one-run observations, not performance guarantees.

## 32k runtime check (2026-12-15)

Measured once on the same `gamingrig` (RTX 3060 Ti 8 GiB, Ryzen 7 5800X, 15 GiB RAM) after changing `OLLAMA_NUM_PARALLEL` from 2 to 1 and adding `OLLAMA_KEEP_ALIVE=30m`, while keeping `OLLAMA_CONTEXT_LENGTH=32768`, `OLLAMA_KV_CACHE_TYPE=q8_0` and flash attention. This is a one-run observation, not a broad benchmark or a performance guarantee.

- **Before (two slots):** `ollama ps` reported `8.2 GB` and `16%/84% CPU/GPU`; the runtime log loaded only 31/37 layers on the GPU and allocated two 32k slot caches.
- **After (one slot):** `ollama ps` reported `5.4 GB`, `100% GPU` and context 32768; the log loaded 37/37 layers on the GPU, allocated one 32768-cell KV cache of 2448 MiB, and `nvidia-smi` showed about 5295/8192 MiB VRAM in use during inference.
- **Speed:** warm generation was about 118-120 tokens/s; prompt evaluation was about 3500-4600 tokens/s (5,509 tokens in 1.37 s and 9,836 tokens in 2.79 s). The first request after a fresh model load took about 17.5 s of one-time warm-up; the keep-alive avoids paying that again during a working session, at the cost of holding about 5.3 GiB VRAM while idle for up to 30 minutes.
- **Thinking:** without `reasoning_effort: none`, Ollama's OpenAI-compatible endpoint left Qwen3 thinking on, spent the output budget on hidden reasoning and returned empty visible content; with it, a short answer took 4 tokens and about 50 ms.

## Qwen3.5-9B check on gamingrig (2026-12-15)

Installed `qwen3.5-9b-q4km` through `dominara exec ai-server install qwen3.5-9b-q4km`: the host download passed its pinned SHA-256 check, was imported into Ollama 0.40.22, and became the active model. It uses the same one-slot, 32,768-context runtime settings as the 4B check above (including `OLLAMA_KV_CACHE_TYPE=q8_0` and flash attention).

- **GPU fit:** `ollama ps` reported `6.0 GB`, `100% GPU` and context `32768`; `nvidia-smi` showed about 5.9 GiB of 8 GiB VRAM in use while the model was loaded. All processing stayed on the RTX 3060 Ti. Qwen3.5's hybrid attention (Gated DeltaNet plus only a few full-attention layers) keeps its KV cache much smaller than the 4B model's 32k cache.
- **Speed:** a warm 32-token test reply (`offline inference OK`, 4 generated tokens) finished in 0.16 s; a warm 127-token generated reply took 1.89 s including prompt evaluation (about 67 tokens/s end to end).
- **Thinking:** with `reasoning_effort: none`, the OpenAI-compatible endpoint returned the visible answer immediately and the smoke check passed without printing prompt or answer.

This is one-run evidence on this card, not a quality benchmark or a broad performance guarantee.

## What is next

1. Repeat the 32k one-slot check on other machines and GPUs (including systems without an NVIDIA card) and watch memory and the other services during a long session. Additional parallel slots remain an opt-in for cards with enough VRAM for another KV cache, not the default. The `qwen3.5-9b-q4km` result above is for the RTX 3060 Ti; an 8B-class model may not fit on smaller cards.
2. Run a real OpenCode session from another device against `ai-server:11434/v1` (streaming and a tool round trip) and a real Open WebUI conversation at the same time; verify the waiting client is queued cleanly and the other services stay healthy.
3. Add the AI advice to the wizard (it exists as `scripts/probe.sh --ai` but no screen calls it yet), and compare a module's `RAM_MB`/`VRAM_MB`/`GPU` with the machine on the review screen.
4. Structured diagnostics (#59) and bounded read-only MCP tools (#58) for a separately permissioned Homelab Copilot.
5. NVIDIA CDI access was explicitly enabled and GPU inference verified on the gaming rig. No GPU is attached automatically on other machines. CPU inference, other GPUs and concurrent clients remain unvalidated.
