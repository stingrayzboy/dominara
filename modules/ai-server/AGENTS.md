# ai-server: local inference and model configuration

## Scope

`ai-server` owns `ai-runtime` (Ollama) and `ai-config`; `ai-client` owns
Open WebUI. Both are opt-in. Preserve these IDs to avoid orphaning state.
For a model bug start with `modules/ai-server/models.conf`, `scripts/ai-server.sh` and
`tests/model-ops.test.sh` from the repository root.

## Safety

- The runtime network is internal. Port 11434 has no login and uses HTTP:
  the trusted LAN or Tailscale is the boundary. Never forward it publicly.
  `AI_SERVER_URL` may point to a different host. The client has its own
  login and state under `~/homeserver/appdata/ai-client`.
- The config endpoint reads the active ID from
  `~/homeserver/appdata/ai-config/code/active-model`. Use the existing
  helper and `exec ai-server use`; keep API and consumer config consistent.
- Prefer the reviewed, digest-pinned catalog. Preserve `list --offline`.
  Only explicit live searches may query the external catalogs. Confirm the
  selection, verify downloads before activation and preserve shared layers.
  Temporary download connectivity must not change the runtime network.
- One request slot, 32,768-token context, 8 GiB GPU target; no default CPU
  or memory limit. `gpu enable` needs owner confirmation and a functioning
  NVIDIA CDI device. Never infer hardware from another server.

## Verification

Run `bash tests/local-ci.sh ai-platform model-ops` for model changes.
For UI issues see the [client guide](../ai-client/AGENTS.md). Verify inference separately
from loading a config or listing models. See the [platform guide](../../docs/AI_PLATFORM.md)
only for architecture, hardware or deployment questions.
