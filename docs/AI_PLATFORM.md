# Local AI platform: architecture decisions

**Status: architecture proposal with a one-host runtime spike.** Nothing here installs an AI module yet. This file records decisions for future AI modules (the umbrella issue is #23), what already exists, and how each claim is labelled. Hardware advice and resource-aware manifest fields are read-only implementation groundwork in the separate follow-up PR. Runtime measurements below are experimental evidence, not product validation. If this file disagrees with the code, the code wins; fix this file.

**The idea.** Your server runs the AI. Your AI understands your server. You decide what your AI is allowed to do. Two separate applications share replaceable
infrastructure: a **Homelab Copilot** (knows the server) and a **Personal AI** (a private general assistant). Both are optional, and the project is fully functional with no AI module installed. **Inference and AI data stay on the user's machine.** Runtime/model downloads may use the internet only after the person reviews and approves the version, source, size and license. No hosted inference, external AI API, telemetry, or cloud fallback is in scope.

## How claims are labelled

| Label | Meaning |
|---|---|
| **Implemented** | the code exists and its tests pass |
| **Simulated** | covered by a made-up machine in `tests/fixtures/machines/ai-*`, not a real computer |
| **Experimentally validated** | run once on real hardware, with the result written down |
| **Physically verified** | repeated on real hardware, with the measurements published |

Right now: the hardware assessment (decision 8) and manifest fields (decision 9) are **implemented**, and their machines are **simulated**. No AI module exists. A bounded runtime/model spike has been run once on real hardware; see **Runtime spike** below. It does not establish support across machines or workloads.

## Decisions

### 1. Modules, and what depends on what
Every deployable part is an ordinary module (manifest, units, data paths, health, removal that keeps data). The first set, and only the first set, is:

```
ai-runtime  <-  ai-gateway  <-  ai-personal
                     ^       <-  ai-copilot  <-(optional)-  ai-mcp
```
An interface needs only the gateway, and the gateway needs only a runtime, so **either interface installs without the other, and without MCP**. Not built until something needs it: `ai-knowledge` (documents and retrieval) and `ai-agent`. `ai-external-providers` is outside the current local-only scope and needs a new product decision before it is considered. Names are provisional until modules exist.

### 2. Profiles are presets
"Homelab Copilot", "Personal AI" and "Full AI" only tick ordinary modules on the review screen. The person can see and change every tick. No hidden service, download, account, timer or open port.

### 3. Who owns the models
Models live under `ai-runtime`'s data path, so removing an interface never removes a model, and removing the runtime keeps them unless the person deletes the data (same rule as every module).
Downloads are shown first (source, version, license, size and estimated memory) and need a yes. Pin selected artifacts by digest where the source supports it. Downloading is a setup/update action, never an inference-time dependency.

### 4. The gateway and the two workspaces
One provider-neutral, OpenAI-style API on the private container network. Each workspace (copilot, personal) has its own token, quota, history store and local-model policy. **AI services have no outbound access by default**: inference, prompts, responses and telemetry stay local. Runtime/model downloads happen only through the explicit reviewed setup/update action. If the local model is missing or busy, return a clear error; never contact a hosted service. Internet providers are out of scope for this phase.

### 5. Security is code, not a prompt
Permission stages: **OBSERVE** (read-only, allowlisted, redacted; the default), **PLAN** (a structured plan that changes nothing), **EXECUTE** (off by default; only after an approval bound to the exact operation,
target and parameters, with expiry, and preconditions checked again at that moment). No arbitrary shell, `sudo`, Podman socket or filesystem access, and no secrets, are ever given to a model.
EXECUTE waits for the authorization, audit and plan work (#60, #61, #63).

### 6. The two workspaces are walls
Personal AI cannot reach the Copilot's tools or any server secret. The Copilot cannot read Personal AI's documents unless the person shares a chosen source. Anything retrieved from a document
is untrusted text: it can never grant a permission or override a policy.

### 7. Resource budget
The AI must not starve the other services. Memory the computer keeps for itself and the other services before the AI gets any is a number the person can change (`HS_AI_RESERVE_MB`, default 6 GB). Concurrency and limits are explicit settings of the modules, with safe defaults. The spike below fit a 4B Q4 model on an 8 GiB NVIDIA card at one request and 2,048-token context; larger models and contexts remain untested.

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
Optional manifest keys, read and validated by `lib/modules.sh`: `DISK_MB` (whole number), `VRAM_MB` (whole number) and `GPU` (`none`, `optional`, `required`). No existing module sets them, so nothing changes today.
The AI modules will, and the review screen will check them against the probe.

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

**What this tells us:** generation speed was effectively tied on this card. llama.cpp is the provisional Phase 1 candidate because its tested server started faster and its image was smaller (4.43 GiB vs. Ollama's 5.08 GiB), and it did not attempt a hosted service call. This is not a final support commitment: repeat the comparison with a pinned stable llama.cpp image before shipping. Ollama remains viable if its simpler model management wins in implementation, but cloud behavior must be explicitly disabled and tested. Peak host memory availability fell to about 6.6 GiB during the Ollama run; the 6 GiB reserve remains important. The artifacts and containers were removed afterward; disk returned to 51 GiB free and all pre-existing services remained healthy.

## What is next

1. **Phase 1:** build `ai-runtime` and `ai-gateway` using a pinned stable runtime image, reviewed/pinned model downloads, egress disabled for AI services, and a real offline-inference check.
2. **Phase 2:** the read-only Homelab Copilot, starting with the structured evidence layer (#58, #59), which needs no model.
3. Repeat hardware and runtime checks on other supported machine/GPU combinations before describing them as supported.
