#!/usr/bin/env bash
# check  Run Nextcloud's status check.
# users  List Nextcloud accounts.
# apps  List installed apps.
# storage  Measure files and application data.
# cron status  Show background job mode and last run time.  cron status
# maintenance status|enable|disable [--dry-run]  Maintenance mode blocks normal access.  maintenance status
# scan [USER] [--dry-run]  Index one user's files, or all files when omitted.  scan alice --dry-run
# repair [--dry-run]  Run Nextcloud maintenance:repair.  repair --dry-run
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/../lib/operations.sh"
op_begin files user default "$@"
occ=(podman exec -u www-data nextcloud php /var/www/html/occ)
case "$*" in
  check) op_exec "${occ[@]}" status ;;
  users) op_exec "${occ[@]}" user:list ;;
  apps) op_exec "${occ[@]}" app:list ;;
  storage) op_exec podman unshare du -sh "$HOME/homeserver/"{data/nextcloud,appdata/nextcloud} ;;
  "maintenance status") op_exec "${occ[@]}" maintenance:mode ;;
  "cron status")
    echo "Background job mode:"
    "${occ[@]}" config:app:get core backgroundjobs_mode || exit 1
    echo "Last run (Unix time):"
    op_exec "${occ[@]}" config:app:get core lastcron ;;
esac
verb="$1"; shift
case "$verb" in
  scan)
    action=(files:scan --all)
    if [ "$#" -gt 0 ] && [ "$1" != --dry-run ]; then
      [[ "$1" =~ ^[a-zA-Z0-9_][a-zA-Z0-9_@.-]*$ ]] || op_usage "Expected a user ID."
      action=(files:scan "$1"); shift
    fi ;;
  maintenance)
    case "${1:-}" in
      enable) action=(maintenance:mode --on) ;;
      disable) action=(maintenance:mode --off) ;;
      *) op_usage "maintenance status | enable | disable" ;;
    esac
    shift ;;
  repair) action=(maintenance:repair) ;;
  *) op_usage "Unknown files command: $verb" ;;
esac
echo "Nextcloud: ${action[*]}"
if op_dry_run "$@"; then exit 0; fi
op_confirm files
op_exec "${occ[@]}" "${action[@]}"
