#!/usr/bin/env bash
# Manage local models and inference.
#   ai-server.sh list [QUERY] [--offline]  List local and live models; offline contacts nothing.  list --offline
#   ai-server.sh install [MODEL]  Review, download, verify, import and activate a model.  install qwen3-4b-q4km
#   ai-server.sh use MODEL  Switch to an installed model.  use qwen3-4b-q4km
#   ai-server.sh check [MODEL]  Test inference without printing the prompt.
#   ai-server.sh gpu enable|disable|status|stats  Inspect or change NVIDIA access.  gpu status
# show MODEL  Inspect download and runtime state.  show qwen3-4b-q4km
# verify MODEL  Check the recorded GGUF checksum.  verify qwen3-4b-q4km
# storage  Measure local files in the container user namespace.
# ps  List loaded models.
# load MODEL  Warm an installed model.  load qwen3-4b-q4km
# unload MODEL  Free model memory without deleting files.  unload qwen3-4b-q4km
# run MODEL  Open an interactive chat.  run qwen3-4b-q4km
# benchmark MODEL  Time one fixed prompt.  benchmark qwen3-4b-q4km
# catalog  List the reviewed catalog without network requests.
# remove MODEL [--keep-download | --download-only] [--clear-active] [--dry-run]
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/../lib/operations.sh"
op_detailed_help=remove op_begin ai-server user default "$@"
case "${1:-}" in
  catalog) [ "$#" = 1 ] || op_usage "catalog takes no arguments"; exec "$here/ai-model.sh" list --offline ;;
  ps|load|unload|show|verify|storage|remove|run|benchmark)
    . "$here/../lib/aimodel.sh"
    export HS_AI_DEFAULT_MODEL_ID HS_AI_ACTIVE_MODEL_FILE
    exec python3 "$here/model-ops.py" "$@" ;;
  list) shift; exec "$here/ai-model.sh" list "$@" ;;
  install) shift; exec "$here/ai-model.sh" install "$@" ;;
  use) shift; exec "$here/ai-model.sh" use "$@" ;;
  check) [ "$#" -le 2 ] || op_usage "check [MODEL]"; shift; exec "$here/ai-check.sh" "$@" ;;
  gpu) shift; if [ "${1:-}" = stats ]; then [ "$#" = 1 ] || op_usage "gpu stats"; op_exec nvidia-smi; fi
       exec "$here/ai-gpu.sh" "$@" ;;
  *) echo "ai-server: unknown command: $1 (try: ai-server.sh --help)" >&2; exit 2 ;;
esac
