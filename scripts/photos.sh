#!/usr/bin/env bash
# check  Ping the photo server.
# storage  Measure photo and application data.
# statistics  Show photo and video totals.
# users  List Immich accounts.
# libraries  List external library names and UUIDs.
# jobs  Inspect background queue statistics.
# thumbnails status  Inspect the thumbnail queue.  thumbnails status
# scan LIBRARY_UUID [--dry-run]  Use a UUID from libraries to queue one external rescan.  scan 12345678-abcd-1234-5678-123456789012 --dry-run
# ml status|check|logs|start|stop|restart  Manage only the optional learning service.  ml check
# API queries use ~/.config/homeserver/photos.key (Immich API key, mode 600).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/../lib/operations.sh"
op_begin photos user default "$@"
case "$1" in
  ml)
    shift
    if [ "$#" = 1 ] && [ "$1" = check ]; then op_exec podman exec immich-machine-learning python3 /usr/src/healthcheck.py; fi
    op_begin photos user immich-machine-learning.service "$@"
    op_usage "Unknown machine learning command." ;;
  storage)
    [ "$#" = 1 ] || op_usage storage
    op_exec podman unshare du -sh "$HOME/homeserver/"{data/photos,appdata/immich} ;;
esac
. "$here/../lib/config.sh" && hs_config_load network || exit 1
. "$here/../lib/render.sh"
. "$here/../lib/app-api.sh"
base="http://$(hs_bind_host EXPOSE_IMMICH):$PORT_IMMICH/api"
if [ "$1" = scan ]; then
  [[ ${2:-} =~ ^[[:xdigit:]]{8}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{4}-[[:xdigit:]]{12}$ ]] ||
    op_usage "scan requires a library ID from libraries."
  target="$base/libraries/$2/scan"; shift 2
  echo "Library: ${target%/scan}"
  app_scan photos "$target" x-api-key "$@"
  exit
fi
case "$*" in
  check) app_request photos "$base/server/ping" public; echo; exit ;;
  statistics) endpoint=server/statistics ;;
  users) endpoint=admin/users ;;
  libraries) endpoint=libraries ;;
  jobs) endpoint=queues ;;
  "thumbnails status") endpoint=queues/thumbnailGeneration ;;
  *) op_usage "Expected a photos command; try --help." ;;
esac
app_request photos "$base/$endpoint" x-api-key | python3 -c '
import json, sys
data = json.load(sys.stdin)
action = sys.argv[1]
if action == "statistics":
    print("Photos:", data["photos"], "Videos:", data["videos"], "Bytes:", data["usage"])
elif action in ("users", "libraries"):
    for row in data:
        print(row["id"], row["name"])
else:
    for row in (data if action == "jobs" else [data]):
        print(row["name"], "paused" if row["isPaused"] else "running", json.dumps(row["statistics"]))
' "$1"
