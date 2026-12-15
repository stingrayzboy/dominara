#!/usr/bin/env bash
# The AI server's own commands (run through: dominara exec ai-server ...).
#   ai-server.sh list [QUERY] [--offline]  reviewed catalog, live Ollama/Hugging Face listings and what is installed (--offline contacts nothing)
#   ai-server.sh install [MODEL]         review, download, verify, import and activate a catalog, Ollama or Hugging Face model
#   ai-server.sh use MODEL               switch to a model already installed in the runtime
#   ai-server.sh check [MODEL]           one real completion, without printing the prompt
#   ai-server.sh gpu enable|disable|status  NVIDIA access for the runtime (it explains and asks first)
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
usage() { awk 'NR>1 && /^#/ {sub(/^# ?/,""); print; next} NR>1 {exit}' "$0"; }
case "${1:-}" in
  -h|--help) usage; exit 0 ;;
  '') usage >&2; exit 2 ;;
  list) shift; exec "$here/ai-model.sh" list "$@" ;;
  install) shift; exec "$here/ai-model.sh" install "$@" ;;
  use) shift; exec "$here/ai-model.sh" use "$@" ;;
  check) shift; exec "$here/ai-check.sh" "$@" ;;
  gpu) shift; exec "$here/ai-gpu.sh" "$@" ;;
  *) echo "ai-server: unknown command: $1 (try: ai-server.sh --help)" >&2; exit 2 ;;
esac
