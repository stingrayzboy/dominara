#!/usr/bin/env bash
# Common command boundary for private media services. Application output can
# contain credentials and provider URLs. Only emit fixed diagnostic categories.
. "$here/../lib/operations.sh"
media_commands() {
  local app="$1" verb="${2:-}" lines=100
  shift
  if [ "$verb" = status ] && [ "$#" = 1 ]; then
    [ "$app" != qbittorrent ] || echo "Ordinary connection — no VPN."
    op_exec systemctl --user is-active "$app.service"
  fi
  if [ "$verb" = logs ] && [ "${2:-}" != --help ] && [ "${2:-}" != -h ]; then
    shift
    if [ "$#" = 2 ] && [ "$1" = --lines ]; then lines="$2"
    elif [ "$#" != 0 ]; then op_usage "Use logs [--lines 1..200]"; fi
    [[ $lines =~ ^([1-9][0-9]?|1[0-9][0-9]|200)$ ]] || op_usage "Use 1 to 200 lines."
    journalctl --user --no-pager -u "$app.service" -n "$lines" -o cat |
      awk '{s=tolower($0); if(s~/permission denied/) print "Permission denied";
            else if(s~/no space left/) print "Storage full";
            else if(s~/address already in use/) print "Port conflict";
            else if(s~/error|fail/) print "Service error (details withheld)";
            else print "Service event (details withheld)"}'
    return
  fi
  op_begin "$app" user default "$@"
  [ "$verb" = check ] || op_usage "Unknown command: $verb"
  if [ "$app" = qbittorrent ] && [ "$#" = 2 ] && [ "$2" = --login ]; then
    op_exec python3 -I "$here/../lib/media-login.py"
  fi
  [ "$#" = 1 ] || op_usage "check takes no arguments"
  systemctl --user is-active --quiet "$app.service" || op_error "$app is not running."
  echo "$app running."
  podman healthcheck run "$app" >/dev/null 2>&1 || op_error "Application not ready."
  echo "Application ready. Peer integrations unverified; use the connection tests in the Web UI."
}
