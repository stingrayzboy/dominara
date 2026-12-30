# mcp: local AI assistant integration

## Scope

`scripts/setup-mcp-observe.sh` installs the pinned SDK and the private
environment. `scripts/mcp-observe-launch.sh` starts the adapter in a bounded
transient user scope. `scripts/mcp-observe.py`, `lib/diagnostics.py`, and the
MCP policy and audit helpers provide the tools. This is a system module so
`dominara add mcp` and `dominara remove mcp` own its lifecycle.

## Safety

- MCP is optional, runs as the normal user, exposes no network listener and
  does not install or start an AI model.
- The module owns only `~/homelab/mcp`; do not put user data there.
- Keep EXECUTE disabled. PLAN may preview only the operations registered by
  the adapter; it cannot authorize or execute them.
- Python venv package installation requires a separate sudo confirmation.
  Never silently install a system package.

## Verification

Run `bash tests/local-ci.sh mcp-observe module lifecycle wizard static`.
Check that add installs the pinned environment, the generated client launcher
uses the active Dominara release, and remove removes the MCP environment while
leaving unrelated modules and the user's files alone.
