#!/usr/bin/env bash
# status  Show drive, backup and restore evidence.
# schedule  List backup and verification timers.
# history  Read recent backup and verification logs.
# snapshots  List saved snapshots.
# browse SNAPSHOT [PATH]  List files in latest or a hexadecimal snapshot ID.  browse latest
# run [--dry-run]  Queue a backup.  run --dry-run
# verify [--dry-run]  Queue a restore test.  verify --dry-run
# restore SNAPSHOT EMPTY_FOLDER [PATH ...] [--dry-run]  Restore files, never load a database.  restore latest ~/recovered --dry-run
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/../lib/operations.sh"
timers=(homeserver-backup.timer homeserver-backup-verify.timer)
op_begin backup jobs default "$@"
. "$here/../lib/config.sh" && hs_config_load storage backup || exit 1
restore="$here/../backup/restore.sh"
metric() {
  local file="$BACKUP_PROM_DIR/$1.prom"
  if [ -r "$file" ]; then awk -v key="homeserver_$2" '$1==key {print $2}' "$file"; fi
}
timestamp() {
  if [[ "$1" =~ ^[1-9][0-9]{0,10}$ ]]; then date -d "@$1" -Is; else echo unknown; fi
}
report() {
  local status last verified stamp success now bad=0
  now="$(date +%s)"
  if mountpoint -q "$BACKUP_MOUNT" && [ -f "$BACKUP_MOUNT/.homeserver-backup" ]; then
    df -h "$BACKUP_MOUNT"
  else echo "Backup drive missing or unrecognized."; bad=1; fi
  status="$(metric backup backup_last_run_status)"
  last="$(metric backup backup_last_success_timestamp_seconds)"
  verified="$(metric backup_verify backup_verify_status)"
  stamp="$(metric backup_verify backup_verify_timestamp_seconds)"
  success="$(metric backup_verify backup_verify_last_success_timestamp_seconds)"
  if [ "$verified" = 0 ]; then success="$stamp"
  elif [ -r "$BACKUP_STATE/last_verify_success" ]; then success="$(cat "$BACKUP_STATE/last_verify_success")"; fi
  echo "Last backup status (0 OK, 1 failed, 2 warning): ${status:-unknown}"
  echo "Last successful backup: $(timestamp "$last")"
  echo "Last restore test: $(timestamp "$stamp")"
  echo "Last successful restore test: $(timestamp "$success")"
  if [ "$verified" = 0 ] && [[ "$stamp" =~ ^[1-9][0-9]{0,10}$ ]] && (( stamp <= now && now-stamp <= 8*86400 )); then
    echo "Restore test: passed"
  elif [ "$verified" = 1 ]; then echo "Restore test: failed"; bad=1
  else echo "Restore test: unverified or stale"; bad=1; fi
  if [ "$status" != 0 ] || ! [[ "$last" =~ ^[1-9][0-9]{0,10}$ ]] || (( last > now || now-last > 2*86400 )); then
    echo "Backup: unsuccessful, missing or stale"; bad=1
  fi
  systemctl --user list-timers --all --no-pager "${timers[@]}"
  return "$bad"
}
status_json() {
  local drive=missing status last verified stamp success now
  now="$(date +%s)"
  if mountpoint -q "$BACKUP_MOUNT" && [ -f "$BACKUP_MOUNT/.homeserver-backup" ]; then drive=available; fi
  status="$(metric backup backup_last_run_status)"; last="$(metric backup backup_last_success_timestamp_seconds)"
  verified="$(metric backup_verify backup_verify_status)"; stamp="$(metric backup_verify backup_verify_timestamp_seconds)"
  success="$(metric backup_verify backup_verify_last_success_timestamp_seconds)"
  if [ "$verified" = 0 ]; then success="$stamp"
  elif [ -r "$BACKUP_STATE/last_verify_success" ]; then success="$(cat "$BACKUP_STATE/last_verify_success")"; fi
  python3 - "$drive" "${status:-unknown}" "${last:-unknown}" "${stamp:-unknown}" "${success:-unknown}" "$verified" "$now" <<'PY'
import datetime, json, re, sys
drive, status, last, stamp, success, verified, now = sys.argv[1:]
def iso(value):
    if not re.fullmatch(r"[1-9][0-9]{0,10}", value): return "unknown"
    return datetime.datetime.fromtimestamp(int(value), datetime.timezone.utc).isoformat(timespec="seconds").replace("+00:00", "Z")
def age(value):
    return max(0, int(now) - int(value)) if re.fullmatch(r"[1-9][0-9]{0,10}", value) and int(value) <= int(now) else None
restore = "passed" if verified == "0" else "failed" if verified == "1" else "unknown"
print(json.dumps({"schema":1,"ok":True,"drive":drive,"last_backup_status":status,
    "last_successful_backup":iso(last),"last_restore_test":iso(stamp),
    "last_successful_restore_test":iso(success),"restore_test":restore,
    "backup_age_seconds":age(last),"restore_age_seconds":age(stamp),
    "restore_success_age_seconds":age(success)},separators=(",",":")))
PY
}
verb="$1"; shift
case "$verb" in
  status|history|schedule|snapshots)
    if [ "$verb" = status ] && [ "${1:-}" = --json ] && [ "$#" = 1 ]; then status_json; exit 0; fi
    [ "$#" = 0 ] || op_usage "$verb takes no arguments"
    case "$verb" in
      status) report ;;
      history) op_begin backup jobs default logs ;;
      schedule) op_exec systemctl --user list-timers --all --no-pager "${timers[@]}" ;;
      snapshots) op_exec bash "$restore" list ;;
    esac ;;
  run|verify)
    unit=homeserver-backup.service
    if [ "$verb" = verify ]; then unit=homeserver-backup-verify.service; fi
    echo "Queue $unit"
    if op_dry_run "$@"; then exit 0; fi
    op_confirm backup
    systemctl --user start --no-block "$unit"
    echo "Job requested. Check history for the outcome." ;;
  browse|restore)
    [[ ${1:-} =~ ^(latest|[0-9a-f]{4,64})$ ]] || op_usage "Use latest or a snapshot ID."
    dry=0
    if [ "$verb" = restore ] && [ "${!#}" = --dry-run ]; then
      dry=1
      set -- "${@:1:$#-1}"
    fi
    for arg in "$@"; do [[ -n "$arg" && "$arg" != -* ]] || op_usage "Expected paths, not options."; done
    if [ "$verb" = browse ]; then
      [ "$#" -le 2 ] || op_usage "browse SNAPSHOT [PATH]"
      op_exec bash "$restore" ls "$@"
    fi
    [ "$#" -ge 2 ] || op_usage "restore SNAPSHOT EMPTY_FOLDER [PATH ...]"
    echo "Restore files from $1 to $2"
    if [ "$#" -gt 2 ]; then printf '  Include: %s\n' "${@:3}"; else echo "  All files"; fi
    [ "$dry" = 0 ] || exit 0
    op_confirm backup
    op_exec bash "$restore" get "$@" ;;
  *) op_usage "Unknown backup command: $verb" ;;
esac
