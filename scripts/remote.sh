#!/usr/bin/env bash
# ip  Show this host's Tailscale addresses.
# devices  List Tailscale peers.
# check  Check daemon and connection readiness.
# connect [--dry-run]  Reconnect with saved settings.  connect --dry-run
# disconnect [--dry-run]  Disconnect only from a local Linux console; keep the account.  disconnect --dry-run
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/../lib/operations.sh"
op_begin remote inspect tailscaled.service "$@"
verb="$1"; shift
case "$verb" in
  ip|devices|check) [ "$#" = 0 ] || op_usage "$verb takes no arguments." ;;
esac
case "$verb" in
  ip) op_exec tailscale ip ;;
  devices) op_exec tailscale status ;;
  check)
    systemctl is-active --quiet tailscaled.service || op_error "Tailscale daemon is not active."
    tailscale status --json | python3 -c '
import sys,json
state=json.load(sys.stdin).get("BackendState", "unknown")
print("Tailscale:", state)
sys.exit(0 if state == "Running" else 1)' ;;
  connect|disconnect)
    dry=0
    if op_dry_run "$@"; then dry=1; fi
    if [ "$verb" = disconnect ]; then
      echo "Disconnect Tailscale. Services bound to its address will become unreachable."
      if [ -n "${SSH_CONNECTION:-}${SSH_CLIENT:-}${SSH_TTY:-}" ]; then
        op_error "Refusing to disconnect from SSH. Use the server's local terminal."
      fi
      # SSH variables are absent in Cockpit, tmux and other pseudoterminals.
      # Require positive proof of a local virtual console, not just a tty.
      if [ "$dry" = 0 ]; then
        terminal="$(tty 2>/dev/null || true)"
        [[ "$terminal" =~ ^/dev/tty[0-9]+$ ]] &&
          [ "$(loginctl show-session self -p Remote --value)" = no ] &&
          [ "$(loginctl show-session self -p TTY --value)" = "${terminal#/dev/}" ] ||
          op_error "Disconnect requires a verified local Linux console."
      fi
      action=down
    else
      echo "Connect Tailscale with the saved settings."
      action=up
    fi
    [ "$dry" = 0 ] || exit 0
    op_confirm remote
    op_exec sudo tailscale "$action" ;;
  *) op_usage "Unknown remote command; try --help." ;;
esac
