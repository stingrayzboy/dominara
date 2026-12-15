#!/usr/bin/env bash
# display   list DRM connectors and their current state
# audio     list available ALSA playback devices
# check     check Kodi, the attached display and the Jellyfin endpoint
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/../lib/operations.sh"
op_begin settop system kodi-appliance.service "$@"
[ "$#" = 1 ] || op_usage "Expected one settop command."
case "$1" in
  display)
    found=0
    for file in "${KODI_DRM_DIR:-/sys/class/drm}"/card*-*/status; do
      [ -r "$file" ] || continue
      connector="${file%/status}"
      printf '%s: %s\n' "${connector##*/}" "$(cat "$file")"
      found=1
    done
    [ "$found" = 1 ] || op_error "No readable DRM connectors." ;;
  audio) op_exec aplay -l ;;
  check)
    failed=0
    systemctl is-active kodi-appliance.service || failed=1
    if "$here/../host/kodi/display-connected"; then echo "Display connected."
    else echo "No display detected."; failed=1; fi
    bash "$here/media.sh" check || failed=1
    exit "$failed" ;;
  *) op_usage "Unknown settop command: $1" ;;
esac
