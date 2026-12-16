#!/usr/bin/env bash
# check  Check Jellyfin's public health endpoint.
# libraries  List library names and paths.
# sessions  Show devices and current playback.
# activity  Show the latest 20 activity entries.
# transcodes  List sessions using the transcoder.
# storage  Measure media and application data.
# scan [--dry-run]  Request a library refresh.  scan --dry-run
# hwaccel status|check|enable [--dry-run]  Inspect acceleration or enable it with a possible restart.  hwaccel enable --dry-run
# API calls use ~/.config/homeserver/media.key (Jellyfin API key, mode 600).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/../lib/operations.sh"
op_begin media user default "$@"
case "$1" in
  hwaccel)
    case "$*" in
      "hwaccel status"|"hwaccel check"|"hwaccel enable --dry-run")
        exec "$here/jellyfin-hwaccel.sh" --dry-run ;;
      "hwaccel enable")
        echo "This may restart Jellyfin and interrupt playback."
        op_confirm media
        exec "$here/jellyfin-hwaccel.sh" ;;
      *) op_usage "hwaccel status | check | enable [--dry-run]" ;;
    esac ;;
  storage) [ "$#" = 1 ] || op_usage storage; op_exec podman unshare du -sh "$HOME/homeserver/"{media,jellyfin} ;;
esac
. "$here/../lib/config.sh" && hs_config_load network || exit 1
. "$here/../lib/render.sh"
. "$here/../lib/app-api.sh"
base="http://$(hs_bind_host EXPOSE_JELLYFIN):$PORT_JELLYFIN"
if [ "$1" = scan ]; then shift; app_scan media "$base/Library/Refresh" X-Emby-Token "$@"; exit; fi
[ "$#" = 1 ] || op_usage "Expected one command."
case "$1" in
  check) app_request media "$base/health" public; echo; exit ;;
  libraries) endpoint=Library/VirtualFolders ;;
  sessions|transcodes) endpoint=Sessions ;;
  activity) endpoint='System/ActivityLog/Entries?limit=20' ;;
  *) op_usage "Unknown media command: $1" ;;
esac
app_request media "$base/$endpoint" X-Emby-Token | python3 -c '
import json, sys
action = sys.argv[1]
data = json.load(sys.stdin)
if action == "activity":
    data = data["Items"]
for row in data:
    if action == "libraries":
        print(row["Name"], *row.get("Locations", []))
    elif action == "activity":
        print(row.get("Date"), row["Name"])
    else:
        transcode = row.get("TranscodingInfo")
        if action == "sessions" or transcode:
            print(row.get("UserName", "-"), row.get("DeviceName", "-"),
                  (row.get("NowPlayingItem") or {}).get("Name", "idle"),
                  (transcode or {}).get("VideoCodec", "-"))
' "$1"
