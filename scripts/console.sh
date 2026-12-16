#!/usr/bin/env bash
# url       show the console address for each local IPv4 address
# check     check socket activation and the local Cockpit ping endpoint
# sessions  list active web console sessions
# Service controls manage the listening socket; closing it does not log users out.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/../lib/operations.sh"
op_begin console system cockpit.socket "$@"
[ "$#" = 1 ] || op_usage "Expected one console command."
port="$(sed -n 's/^ListenStream=\([0-9][0-9]*\)$/\1/p' "$here/../host/system/cockpit.socket.d/listen.conf")"
[[ "$port" =~ ^[0-9]+$ ]] || op_error "Could not determine the configured console port."
case "$1" in
  url)
    hostname -I | awk -v port="$port" '{for (i=1;i<=NF;i++) if ($i ~ /^[0-9.]+$/) {print "https://" $i ":" port; found=1}} END {exit !found}' ;;
  check)
    systemctl is-active --quiet cockpit.socket || op_error "Cockpit socket is inactive."
    # Local ping only: the first-run certificate is self-signed. Never send credentials.
    curl -q --noproxy '*' --insecure -fsS --max-time 10 "https://127.0.0.1:$port/ping" |
      python3 -c 'import json,sys; sys.exit(0 if json.load(sys.stdin).get("service") == "cockpit" else 1)'
    echo "Cockpit is responding." ;;
  sessions)
    sessions="$(loginctl list-sessions --no-legend --no-pager)"
    while read -r id _; do
      [ -n "$id" ] || continue
      service="$(loginctl show-session "$id" -p Service --value)"
      if [[ "$service" = cockpit* ]]; then
        echo "Session $id"
        loginctl show-session "$id" -p Name -p RemoteHost -p State
      fi
    done <<< "$sessions" ;;
  *) op_usage "Unknown console command: $1" ;;
esac
