#!/usr/bin/env bash
# Run the optional stdio adapter inside a disposable, bounded user scope.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
env_root="${HS_MCP_OBSERVE_ENV:-$HOME/.local/share/dominara-mcp}"
python="$env_root/bin/python"

[ -x "$python" ] || {
  echo "mcp-observe-launch: MCP Python environment is missing; run scripts/setup-mcp-observe.sh first." >&2
  exit 1
}
command -v systemd-run >/dev/null 2>&1 || {
  echo "mcp-observe-launch: systemd-run is required for the resource-limited MCP scope." >&2
  exit 1
}
runtime_dir="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
case "$runtime_dir" in /*) ;; *) echo "mcp-observe-launch: the systemd user runtime directory must be absolute." >&2; exit 1 ;; esac
[ -d "$runtime_dir" ] || {
  echo "mcp-observe-launch: the systemd user runtime directory is unavailable." >&2
  exit 1
}
[ -S "$runtime_dir/bus" ] || {
  echo "mcp-observe-launch: the systemd user bus socket is unavailable." >&2
  exit 1
}
export XDG_RUNTIME_DIR="$runtime_dir"
export DBUS_SESSION_BUS_ADDRESS="unix:path=$runtime_dir/bus"

unit="dominara-mcp-observe-$$.scope"
exec systemd-run --user --scope --collect --quiet --unit="$unit" \
  --property=MemoryMax=512M --property=MemorySwapMax=0 \
  --property=CPUQuota=100% --property=TasksMax=32 \
  "$python" "$here/mcp-observe.py" "$@"
