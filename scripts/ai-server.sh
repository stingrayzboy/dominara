#!/usr/bin/env bash
# The AI server's own commands (run through: dominara exec ai-server ...).
#   ai-server.sh list                    the local model catalog and what is installed (nothing is contacted)
#   ai-server.sh install [MODEL]         review, download, checksum-check and import a model
#   ai-server.sh check                   one real completion, without printing the prompt
#   ai-server.sh gpu enable|disable|status  NVIDIA access for the runtime (it explains and asks first)
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
usage() { awk 'NR>1 && /^#/ {sub(/^# ?/,""); print; next} NR>1 {exit}' "$0"; }
case "${1:-}" in
  -h|--help) usage; exit 0 ;;
  '') usage >&2; exit 2 ;;
  list) shift; exec "$here/ai-model.sh" list "$@" ;;
  install) shift; exec "$here/ai-model.sh" install "$@" ;;
  check) shift; exec "$here/ai-check.sh" "$@" ;;
  gpu) shift; exec "$here/ai-gpu.sh" "$@" ;;
  *) echo "ai-server: unknown command: $1 (try: ai-server.sh --help)" >&2; exit 2 ;;
esac
