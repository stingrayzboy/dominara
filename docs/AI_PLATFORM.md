# Local AI platform: architecture decisions

**Status: architecture proposal following Phase 0 discovery.** Nothing here installs an AI module or changes the host. This file records decisions for future AI modules (the umbrella issue is #23), what already exists, and how each claim should be labelled. The hardware advice and resource-aware manifest fields described below are proposals, not code in this Phase 0 PR. If this file disagrees with the code, the code wins; fix this file.

**The idea.** Your server runs the AI. Your AI understands your server. You decide what your AI is allowed to do. Two separate applications share replaceable
infrastructure: a **Homelab Copilot** (knows the server) and a **Personal AI** (a private general assistant). Both are optional, and the project is fully functional with no AI module installed.

## How claims are labelled

| Label | Meaning |
|---|---|
| **Implemented** | the code exists and its tests pass |
| **Simulated** | covered by a made-up machine in `tests/fixtures/machines/ai-*`, not a real computer |
| **Experimentally validated** | run once on real hardware, with the result written down |
| **Physically verified** | repeated on real hardware, with the measurements published |

At this stage, these are architecture decisions and proposed capabilities. No AI-specific hardware assessment, AI module, or AI manifest fields are implemented. Nothing is validated on real hardware for AI.

## Decisions

### 1. Modules, and what depends on what
Every deployable part is an ordinary module (manifest, units, data paths, health, removal that keeps data). The first set, and only the first set, is:

```
ai-runtime  <-  ai-gateway  <-  ai-personal
                     ^       <-  ai-copilot  <-(optional)-  ai-mcp
```
An interface needs only the gateway, and the gateway needs only a runtime, so **either interface installs without the other, and without MCP**. Not built until something needs it:
`ai-knowledge` (documents and retrieval), `ai-agent`, `ai-external-providers`. Names are provisional until the modules exist.

### 2. Profiles are presets
"Homelab Copilot", "Personal AI" and "Full AI" only tick ordinary modules on the review screen. The person can see and change every tick. No hidden service, download, account, timer or open port.

### 3. Who owns the models
Models live under `ai-runtime`'s data path, so removing an interface never removes a model, and removing the runtime keeps them unless the person deletes the data (same rule as every module).
Downloads are always shown first (size, memory needed) and need a yes.

### 4. The gateway and the two workspaces
One provider-neutral, OpenAI-style API. Each workspace (copilot, personal) has its own token, quota, history store and provider policy. **There is no silent cloud fallback**: if the local
model is missing or busy, the answer is an error that says so. An external provider is a separate module and must be enabled per workspace on purpose.

### 5. Security is code, not a prompt
Permission stages: **OBSERVE** (read-only, allowlisted, redacted; the default), **PLAN** (a structured plan that changes nothing), **EXECUTE** (off by default; only after an approval bound to the exact operation,
target and parameters, with expiry, and preconditions checked again at that moment). No arbitrary shell, `sudo`, Podman socket or filesystem access, and no secrets, are ever given to a model.
EXECUTE waits for the authorization, audit and plan work (#60, #61, #63).

### 6. The two workspaces are walls
Personal AI cannot reach the Copilot's tools or any server secret. The Copilot cannot read Personal AI's documents unless the person shares a chosen source. Anything retrieved from a document
is untrusted text: it can never grant a permission or override a policy.

### 7. Resource budget
The AI must not starve the other services. Memory the computer keeps for itself and the other services before the AI gets any is a number the person can change (`HS_AI_RESERVE_MB`, default 6 GB).
Concurrency and limits are explicit settings of the modules, with safe defaults.

### 8. Is this computer a good place for AI? (advice, never a block)
The future hardware assessment should extend the existing read-only probe to explain whether a machine is a reasonable place for local AI, **why, and what would improve it**.
- **It must never block.** A weak machine should get a clear warning and an offer to skip; a person who chooses to continue must still be able to install the selected modules.
- **It should explain resource limits.** Consider total and currently available memory, free video memory on supported GPUs, storage, virtual machines and existing workload. Current availability can change while the system is running.
- **It should give upgrade advice only when evidence supports it.** For example, a tower with a known free full-length slot might suit a supported graphics card; an unknown slot state must remain unknown.
- **It must never guess.** Memory slots and PCI Express slots need administrator rights to read; without them, advice should say so rather than name a purchase as certain.
- **Hardware support needs evidence.** Only GPUs validated by this project should count as acceleration. Other graphics can be reported without claiming inference support.
- **Model sizes are planning estimates, not measurements.** Explain context and concurrency trade-offs, account for runtime overhead and current workload, and avoid promising fit or speed from RAM or VRAM alone. Real fit and speed need a real run.

### 9. What a module can say about what it needs
AI modules may declare optional resource requirements in their manifests, such as disk space and GPU/VRAM needs. Any schema extension should remain optional for existing modules and should be checked against probe facts during a user-visible review.

### 10. MCP is an interface
MCP exposes approved capabilities to agents; it does not host models, own the lifecycle or grant permission. The existing lifecycle engine stays the only way anything is installed, changed or removed.
There is no MCP code in this repository yet (#58 to #63 are open).

## What is next
1. **Bounded runtime bake-off** on a real machine, with a download cap and cleanup afterwards, to choose the runtime from measurements.
2. **Phase 1:** `ai-runtime` and `ai-gateway`, the review screen using decision 8, and a real offline-inference check.
3. **Phase 2:** the read-only Homelab Copilot, starting with the structured evidence layer (#58, #59), which needs no model.
