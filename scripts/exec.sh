#!/usr/bin/env bash
# Run a module's own commands through this command.
#   exec.sh MODULE COMMAND [ARGS...]
#   exec.sh ai-server list
#   exec.sh ai-server install qwen3-4b-q4km
# A module has commands when scripts/MODULE.sh exists; MODULE must be one of modules/.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
usage() { awk 'NR>1 && /^#/ {sub(/^# ?/,""); print; next} NR>1 {exit}' "$0"; }
case "${1:-}" in -h|--help) usage; exit 0 ;; "") usage >&2; exit 2 ;; esac
module="$1"; shift
case "$module" in ''|-*|*[!a-z0-9-]*) echo "exec: that is not a module name: $module" >&2; exit 2 ;; esac
[ -d "$here/../modules/$module" ] || { echo "exec: no module called \"$module\" (known: $(cd "$here/../modules" && ls | tr '\n' ' '))" >&2; exit 2; }
runner="$here/$module.sh"
[ -f "$runner" ] || { echo "exec: $module has no commands of its own yet (try: module.sh list, or module.sh --help)." >&2; exit 2; }
exec bash "$runner" "$@"
