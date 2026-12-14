#!/usr/bin/env bash
# Explicitly enable or disable NVIDIA CDI access for the local AI runtime.
set -euo pipefail
usage() { echo "Usage: scripts/ai-gpu.sh enable|disable|status"; }
case "${1:-}" in enable|disable|status) action="$1" ;; *) usage >&2; exit 2 ;; esac
[ "$(id -u)" != 0 ] || { echo "Run as your normal user, not root." >&2; exit 1; }
unit_dir="${XDG_CONFIG_HOME:-$HOME/.config}/containers/systemd"
dropin="$unit_dir/ai-runtime.container.d/20-gpu-nvidia.conf"
marker="# Managed by scripts/ai-gpu.sh"

# Check each path component, not just the final directory. `mkdir -p` and a
# redirection follow symlinked parents, which could otherwise write outside
# the user's systemd configuration tree.
reject_symlink_ancestors() {
  local candidate="$1" parent
  while [ "$candidate" != "." ] && [ "$candidate" != "/" ]; do
    [ ! -L "$candidate" ] || { echo "Refusing to follow a symbolic link in the GPU drop-in path: $candidate" >&2; return 1; }
    parent="${candidate%/*}"
    [ "$parent" != "$candidate" ] || parent="."
    [ -n "$parent" ] || parent="/"
    candidate="$parent"
  done
}
reject_symlink_ancestors "$dropin" || exit 1

case "$action" in
  status)
    if [ -f "$dropin" ] && grep -qxF "$marker" "$dropin"; then echo "NVIDIA CDI is enabled for ai-runtime."
    else echo "NVIDIA CDI is not enabled for ai-runtime."; fi
    if command -v nvidia-ctk >/dev/null 2>&1; then nvidia-ctk cdi list 2>/dev/null | grep '^nvidia.com/gpu=' || true; fi
    exit 0 ;;
  enable)
    command -v nvidia-ctk >/dev/null 2>&1 || { echo "nvidia-ctk is required; no host packages were installed." >&2; exit 1; }
    nvidia-ctk cdi list 2>/dev/null | grep -qx 'nvidia.com/gpu=all' || { echo "NVIDIA CDI device nvidia.com/gpu=all is unavailable." >&2; exit 1; }
    [ -f "$unit_dir/ai-runtime.container" ] || { echo "ai-runtime is not installed." >&2; exit 1; }
    if [ -e "$dropin" ]; then
      grep -qxF "$marker" "$dropin" && { echo "NVIDIA CDI is already enabled."; exit 0; }
      echo "Refusing to overwrite an existing user drop-in: $dropin" >&2; exit 1
    fi
    [ -t 0 ] && [ -t 1 ] || { echo "GPU access requires confirmation at a terminal." >&2; exit 1; }
    echo "This grants ai-runtime access to all NVIDIA GPUs through the existing CDI device. It changes no host driver or permissions."
    printf 'Enable NVIDIA access and restart ai-runtime? [y/N] '
    IFS= read -r answer
    case "$answer" in y|Y|yes|YES) ;; *) echo "No change made."; exit 0 ;; esac
    mkdir -p "$(dirname "$dropin")"
    umask 022
    cat > "$dropin" <<EOF
$marker
[Container]
AddDevice=nvidia.com/gpu=all
EOF
    systemctl --user daemon-reload
    systemctl --user restart ai-runtime.service
    echo "NVIDIA CDI enabled for ai-runtime. Run scripts/ai-check.sh after importing a model."
    ;;
  disable)
    [ -f "$dropin" ] || { echo "NVIDIA CDI is not enabled for ai-runtime."; exit 0; }
    grep -qxF "$marker" "$dropin" || { echo "Refusing to remove a drop-in not created by this script." >&2; exit 1; }
    [ -t 0 ] && [ -t 1 ] || { echo "GPU access changes require confirmation at a terminal." >&2; exit 1; }
    printf 'Disable NVIDIA access and restart ai-runtime? [y/N] '
    IFS= read -r answer
    case "$answer" in y|Y|yes|YES) ;; *) echo "No change made."; exit 0 ;; esac
    rm -f "$dropin"
    rmdir "$(dirname "$dropin")" 2>/dev/null || true
    systemctl --user daemon-reload
    systemctl --user restart ai-runtime.service
    echo "NVIDIA CDI disabled for ai-runtime."
    ;;
esac
