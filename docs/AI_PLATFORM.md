# Local AI platform: architecture decisions

**Status: Phase 1 is merged; AI Server LAN/OpenCode work is underway.** The `ai-runtime` and `ai-gateway` modules provide pinned local inference and an opt-in reviewed model download. This branch adds private-address exposure settings, hashed per-client credentials, OpenAI-compatible streaming/tool-call forwarding, and a client-config download endpoint. Gateway HTTP is loopback-first and intended for trusted private networks; TLS is not required in this phase. Changes are not merged or hardware-validated yet. AI Client UI and high-level selectable `ai-server`/`ai-client` profiles remain future work. Hardware and runtime measurements remain experimental evidence, not broad product validation. If this file disagrees with the code, the code wins; fix this file.

**The idea.** Dominara provides two high-level, independently selectable capabilities:

- **AI Server** hosts a local model runtime (Ollama or llama.cpp) behind the Dominara AI Gateway. It may run on a capable Dominara-managed machine and serve authenticated clients on the same private network.
- **AI Client** provides a local GPT-style web interface for conversations and session history. It runs on a Dominara-managed machine, binds to localhost by default, and can use an AI Server on the same machine or a selected server elsewhere on the LAN. A thin client can provide the UI while a more capable machine does inference.

The existing `ai-runtime` and `ai-gateway` modules are the Phase 1 server foundation; the high-level `ai-server` and `ai-client` selections and client UI are not implemented yet. OpenCode remains a separate client application that can connect to an authenticated AI Server Gateway from another machine; Dominara does not deploy OpenCode or mount its repositories. Future Homelab Copilot capabilities remain separately permissioned and use the same server API without merging their tools or data with general conversations. **Inference stays on the selected model host; client conversations stay with the client unless a feature explicitly sends them to the selected server for inference.** Runtime/model downloads may use the internet only after the person reviews and approves the version, source, size and license. No cloud inference, telemetry, or silent fallback is in scope.

## How claims are labelled

| Label | Meaning |
|---|---|
| **Implemented** | the code exists and its tests pass |
| **Simulated** | covered by a made-up machine in `tests/fixtures/machines/ai-*`, not a real computer |
| **Experimentally validated** | run once on real hardware, with the result written down |
| **Physically verified** | repeated on real hardware, with the measurements published |

Right now: the hardware assessment (decision 8) and manifest fields (decision 9) are **implemented**, and their machines are **simulated**. Phase 1 passed repository CI and one real-host inference check; checks on other machines are still outstanding. See **Phase 1 hardware check** and **Runtime spike** below. Neither establishes broad support across machines or workloads.

## Decisions

### 1. High-level capabilities and deployment modules
Every deployable part is an ordinary module (manifest, units, data paths, health, removal that keeps data). The intended high-level capabilities are:

```
ai-server (high-level selection)
  ├── ai-runtime (Ollama or llama.cpp)
  └── ai-gateway (authenticated model API)

ai-client (local GPT-style web UI and conversation history)
  └── configured AI Server endpoint (local or LAN)

OpenCode on a user device ──authenticated API──> ai-server Gateway
```

The current `ai-runtime` and `ai-gateway` modules implement the server's low-level services. The gateway work on this branch adds private-LAN exposure, hashed revocable client credentials, and streaming/tool-call forwarding. The user-facing `ai-server` selection and independent `ai-client` module are still required. A client can select a local server or configure an authenticated server endpoint on another Dominara machine. OpenCode is installed and managed by its user on a workstation, not by Dominara.


### 2. Profiles are presets
"AI Server", "AI Client" and "Full AI" are convenience selections, never hidden deployments. The person sees and can change every module selection before approval. A client can be configured for the local server or a selected LAN server. No hidden service, download, account, timer or open port.

### 3. Who owns the models
Models live under `ai-runtime`'s data path, so removing an interface never removes a model, and removing the runtime keeps them unless the person deletes the data (same rule as every module).
Downloads are shown first (source, version, license, size and estimated memory) and need a yes. Pin selected artifacts by digest where the source supports it. Downloading is a setup/update action, never an inference-time dependency.

### 4. Server API, clients and workspace boundaries
The AI Server exposes a provider-neutral, OpenAI-style API. Its Gateway is loopback-only by default; the owner may explicitly enable authenticated private-LAN access for client devices. Never expose it publicly or open router ports automatically. Client requests are authenticated with separate, revocable client/workspace credentials. Client UI sessions and conversation history remain on the AI Client; the server processes prompts to produce inference and does not become the session database. OpenCode can connect directly to the server API without running on the server.

For OpenCode, the AI Server provides an authenticated `GET /opencode.json` download. It generates a project-local config for the server URL, selected model, context/output limits and tool support. The JSON refers to a per-client token file under the consumer's home config directory; it never embeds the bearer token, so the downloaded project file is safe to commit. The consumer provisions the token once, downloads the config into each project directory, and starts OpenCode there. Config download requires an active credential of kind `opencode`; browser Basic authentication and API Bearer authentication are supported. HTTP is suitable for a trusted home LAN or a Tailscale connection; use a Tailscale address to keep traffic inside its encrypted tunnel. Do not forward the gateway port publicly. TLS can be added later if a deployment needs it.

**AI services have no outbound access by default**: inference, prompts, responses and telemetry stay on the selected local network boundary. Runtime/model downloads happen only through the explicit reviewed setup/update action. If the local model is missing or busy, return a clear error; never contact a hosted service. Internet providers are out of scope for this phase.

**Phase 1 status:** the Gateway has separate Copilot and Personal bearer tokens, one model and one global in-flight request limit. This branch adds the hashed client-token registry and streaming/tool-call forwarding needed by OpenCode. Its default published binding remains `127.0.0.1`; `EXPOSE_AI_GATEWAY=lan` or `tailscale` is an explicit opt-in. LAN exposure requires setting `AI_GATEWAY_LAN_IP` to a private IPv4 address configured on the host, so a multi-interface machine never guesses the trusted network. Per-client quotas, model policies and the AI Client UI/session store are not implemented.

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

**What this tells us:** generation speed was effectively tied on this card. The spike's llama.cpp image started faster and was smaller, but it was a development build. Phase 1 instead pins the tested Ollama artifact to version `0.40.22` by digest and imports the reviewed GGUF locally; the larger image and slower first request are accepted for a versioned runtime with a tested model-import path. `OLLAMA_NO_CLOUD=1` is set, and the runtime and gateway share an internal-only Podman network. This remains experimental, not a broad support commitment. Peak host memory availability fell to about 6.6 GiB during the Ollama run; the 6 GiB limit/reserve remains important. The artifacts and containers were removed afterward; disk returned to 51 GiB free and all pre-existing services remained healthy.

## Phase 1 use

The AI modules are opt-in and are not part of the default service list. On a server with this version installed, add the gateway (which also selects its required runtime) with `scripts/module.sh install ai-gateway`. Bootstrap creates two private workspace bearer tokens and starts both containers. Run `scripts/ai-model.sh list` to see the local catalog and `scripts/ai-model.sh install qwen3-4b-q4km` to review, download and import the pinned model. The API is available at `http://127.0.0.1:8188/v1`. For an OpenCode device, create a credential on the server with `scripts/ai-client-token.py add workstation --kind opencode`; this creates a mode-600 export file and prints only its path. Transfer it securely to `~/.config/ai-server/workstation.token` on the client, then remove the server export with `scripts/ai-client-token.py forget-export workstation`. Visit `http://SERVER:8188/opencode.json` in a browser, authenticate with username `workstation` and the token, save the downloaded file as `opencode.json` in a project directory, and launch OpenCode there. The generated config points to the selected server/model and reads the token from the protected home-directory file. To enable private-LAN access, set `EXPOSE_AI_GATEWAY=lan` and `AI_GATEWAY_LAN_IP=192.168.1.27` in the network settings, replacing that example with the server's LAN address; then run bootstrap to apply it. The Gateway checks that the selected address belongs to the host. Never forward this port through a router. API traffic is unencrypted over ordinary LAN; treat the LAN as trusted or connect through Tailscale.

OpenCode uses an OpenAI-compatible provider, streaming and tools. See [OpenCode custom providers](https://opencode.ai/docs/models/#compatible).

## Phase 1 hardware check

Validated once on `gamingrig` (Ryzen 7 5800X, 15 GiB RAM, RTX 3060 Ti with 8 GiB VRAM) on 2026-12-14 using a separate `~/dominara-phase1` checkout. The pinned Qwen3-4B Q4_K_M download passed its SHA-256 check and imported successfully. After explicit NVIDIA CDI opt-in, Ollama reported the model at **100% GPU** with a 2.9 GiB model allocation and 2,048-token context. Both AI containers were healthy; Podman reported the AI network `Internal=true`; the existing containers remained running (10 reported healthy; two have no health check). A warm request through `scripts/ai-check.sh` returned a non-empty completion in **5.40 seconds**. About 11 GiB RAM remained available; GPU temperature was 54°C after the request. The smoke check asks Ollama for `reasoning_effort: none`; Qwen3 otherwise spent its small output budget on thinking and returned no visible answer. The host had internet access for the approved model download, so this validates network isolation of the AI containers and local inference, not a physically disconnected host. These are one-run observations, not performance guarantees.

## What is next

1. Phase 1 closeout is merged. The current server foundation is the optional `ai-runtime` + `ai-gateway`; the only physical inference validation is one run on the Ryzen 7 5800X / RTX 3060 Ti machine.
2. **AI Server:** finish and validate the authenticated private-network Gateway and revocable client credentials. Verify OpenCode streaming and tool-call round trips against the selected local runtime; do not deploy OpenCode on the server.
3. **AI Client:** add the optional localhost-first GPT-style web UI, local conversation history, and a setup flow to select the local AI Server or configure an authenticated LAN server endpoint.
4. Continue with structured diagnostics (#59) and bounded read-only MCP tools (#58) for a separately permissioned Homelab Copilot. MCP remains optional and must not add mutation or arbitrary shell access in its first milestone.
5. NVIDIA CDI access was explicitly enabled and GPU inference verified on the gaming rig. The lower-powered mini-PC is a distinct machine; don't infer AI suitability from the gaming rig's results. CPU inference, longer contexts and concurrent requests remain unvalidated.
