# Local AI platform: architecture decisions

**Status: the `ai-server` and `ai-client` modules are in place on this branch; hardware validation is in progress.** `ai-server` runs the pinned local inference runtime (Ollama) with a 32,768-token context and two parallel slots, reachable on the private network (port 11434) with no login of its own. `ai-client` runs Open WebUI and is pointed at it. Neither is enabled by default. There is no API gateway: the network boundary (home LAN, or Tailscale for remote access) is the trust boundary, and the API is HTTP, not encrypted. Hardware and runtime measurements remain experimental evidence, not broad product validation. The architecture decisions below still describe future work where marked. If this file disagrees with the code, the code wins; fix this file.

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
The AI server is meant to use the machine it is on: `ai-server` deliberately sets **no memory or CPU limit**, runs a 32,768-token context and two parallel slots (Open WebUI and OpenCode at once), and halves the KV cache with `OLLAMA_KV_CACHE_TYPE=q8_0`. That can use many GB; the owner can lower the context or parallelism in `quadlet/ai-runtime.container` if other services suffer. The hardware assessment still keeps a reserve when it *advises* (`HS_AI_RESERVE_MB`, default 6 GB), because that is what should be left for the system and other services while a model runs. The spike below fit a 4B Q4 model on an 8 GiB NVIDIA card at one request and 2,048-token context; 32k context with two slots has not been measured yet.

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
There is no MCP code in this repository yet (#58 to #63 are open).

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
dominara exec ai-server list             # the local catalog (nothing is contacted)
dominara exec ai-server install qwen3-4b-q4km  # review, download, checksum-check and import
dominara exec ai-server check            # one real completion, without printing the prompt

dominara add ai-client                   # Open WebUI on port 8080, pointed at this machine's server
```

`dominara exec MODULE COMMAND` is the front end for a module's own scripts: `scripts/exec.sh` dispatches to `scripts/MODULE.sh` (today `ai-server.sh`, which runs `ai-model.sh`, `ai-check.sh` or `ai-gpu.sh`).

- **From Open WebUI:** open `http://<server>:8080`, create the first account (it is the administrator) and pick `qwen3-4b-q4km`.
- **From OpenCode on another device:** provider base URL `http://<server>:11434/v1`, any API key string, model `qwen3-4b-q4km`. The repository and tools stay on that device. The `ai-config` unit also serves that config: `curl -fsSL http://<server>:11435/opencode.json -o opencode.json`.
- **A server on another machine:** set `AI_SERVER_URL=http://<server-address>:11434` in the settings, then run `dominara apply`. `EXPOSE_AI_SERVER=lan` (the default) is what makes it reachable.
- **No authentication:** the API is open to anything that can reach port 11434. Keep it on the home LAN or Tailscale, never on the public internet. Open WebUI has its own login; the model API does not.
- **Two sessions at once:** the runtime has two parallel slots. Open WebUI and OpenCode can each use one; a third request waits.

## Phase 1 hardware check

This is the record of the 2026-12-14 run, when a gateway was still part of the stack. Validated once on `gamingrig` (Ryzen 7 5800X, 15 GiB RAM, RTX 3060 Ti with 8 GiB VRAM) on 2026-12-14 using a separate `~/dominara-phase1` checkout. The pinned Qwen3-4B Q4_K_M download passed its SHA-256 check and imported successfully. After explicit NVIDIA CDI opt-in, Ollama reported the model at **100% GPU** with a 2.9 GiB model allocation and 2,048-token context. Both AI containers were healthy; Podman reported the AI network `Internal=true`; the existing containers remained running (10 reported healthy; two have no health check). A warm request through `scripts/ai-check.sh` returned a non-empty completion in **5.40 seconds**. About 11 GiB RAM remained available; GPU temperature was 54°C after the request. The smoke check asks Ollama for `reasoning_effort: none`; Qwen3 otherwise spent its small output budget on thinking and returned no visible answer. The host had internet access for the approved model download, so this validates network isolation of the AI containers and local inference, not a physically disconnected host. These are one-run observations, not performance guarantees.

## What is next

1. Validate the new defaults (32k context, two parallel slots, no memory limit) on the real hardware: memory use, tokens/s, and whether the other services stay healthy under both sessions. Lower the context or parallelism in the unit if they do not.
2. Run a real OpenCode session from another device against `ai-server:11434/v1` (streaming and a tool round trip) and a real Open WebUI conversation at the same time.
3. Add the AI advice to the wizard (it exists as `scripts/probe.sh --ai` but no screen calls it yet), and compare a module's `RAM_MB`/`VRAM_MB`/`GPU` with the machine on the review screen.
4. Structured diagnostics (#59) and bounded read-only MCP tools (#58) for a separately permissioned Homelab Copilot.
5. NVIDIA CDI access was explicitly enabled and GPU inference verified on the gaming rig. No GPU is attached automatically on other machines. CPU inference, longer contexts and concurrent requests remain unvalidated.
