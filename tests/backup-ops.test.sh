#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"
backup_cli() { run bash "$REPO/scripts/dominara" exec backup "$@"; }
setup() {
  export BACKUP_MOUNT="$HOME/usb" BACKUP_PROM_DIR="$HOME/metrics"
  mkdir -p "$BACKUP_MOUNT" "$BACKUP_PROM_DIR"
  touch "$BACKUP_MOUNT/.homeserver-backup"
  stub mountpoint; stub systemctl; stub podman
}
test_backup_freshness_and_identity() {
  setup
  backup_cli status; assert_rc 1; assert_out unverified
  local now; now="$(date +%s)"
  printf 'homeserver_backup_last_run_status 0\nhomeserver_backup_last_success_timestamp_seconds %s\n' "$now" > "$BACKUP_PROM_DIR/backup.prom"
  printf 'homeserver_backup_verify_status 0\nhomeserver_backup_verify_timestamp_seconds %s\n' "$now" > "$BACKUP_PROM_DIR/backup_verify.prom"
  backup_cli status; assert_rc 0; assert_out "Restore test: passed"
  sed -i "s/$now/$((now-9*86400))/" "$BACKUP_PROM_DIR/backup_verify.prom"
  backup_cli status; assert_rc 1; assert_out stale
  printf 'homeserver_backup_verify_status 1\nhomeserver_backup_verify_timestamp_seconds %s\nhomeserver_backup_verify_last_success_timestamp_seconds 1000000000\n' "$now" > "$BACKUP_PROM_DIR/backup_verify.prom"
  backup_cli status; assert_rc 1; assert_out "Restore test: failed"
  assert_out "Last successful restore test: $(date -d @1000000000 -Is)"
  sed -i 's/status 0/status 2/' "$BACKUP_PROM_DIR/backup.prom"
  backup_cli status; assert_rc 1; assert_out unsuccessful
  rm "$BACKUP_MOUNT/.homeserver-backup"
  backup_cli status; assert_rc 1; assert_out unrecognized
}
test_backup_status_json_is_structured_and_does_not_print_mount_paths() {
  setup; local now; now="$(date +%s)"
  printf 'homeserver_backup_last_run_status 0\nhomeserver_backup_last_success_timestamp_seconds %s\n' "$now" > "$BACKUP_PROM_DIR/backup.prom"
  printf 'homeserver_backup_verify_status 0\nhomeserver_backup_verify_timestamp_seconds %s\n' "$now" > "$BACKUP_PROM_DIR/backup_verify.prom"
  backup_cli status --json; assert_rc 0; assert_not_out "$BACKUP_MOUNT"
  python3 -c 'import json,sys; d=json.loads(sys.stdin.read()); assert d["schema"]==1 and d["ok"] is True and d["drive"]=="available" and d["restore_test"]=="passed" and d["backup_age_seconds"] is not None' <<< "$O"
}
test_restore_refuses_live_data_and_database_flags() {
  setup
  backup_cli restore latest "$HOME/new" --load; assert_rc 2
  backup_cli restore latest "$HOME/new" '/family photos' --dry-run
  assert_rc 0; assert_out 'Include: /family photos'; assert_no_file "$HOME/new"; assert_not_called restic
  run_pty --expect 'Type backup=>backup' -- bash "$REPO/scripts/dominara" exec backup restore latest "$HOME/homeserver/data"
  assert_rc 1; assert_out "scratch folder"; assert_not_called restic
  backup_cli browse latest /photos; assert_rc 0; assert_called 'restic ls -l latest /photos'
}
test_verify_queues_only_a_restore_test() {
  setup
  backup_cli start; assert_rc 2
  backup_cli run --dry-run; assert_rc 0; assert_not_called systemctl
  run_pty --expect 'Type backup=>backup' -- bash "$REPO/scripts/dominara" exec backup verify
  assert_rc 0; assert_out requested; assert_called 'systemctl --user start --no-block homeserver-backup-verify.service'
}
run_tests "$@"
