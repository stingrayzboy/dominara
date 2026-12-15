#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"
files() { run bash "$REPO/scripts/dominara" exec files "$@"; }
test_scans_are_scoped_and_confirmed() {
  stub podman
  files scan --dry-run; assert_rc 0; assert_out 'files:scan --all'
  files scan --all; assert_rc 2
  files repair; assert_rc 1
  files maintenance enable --dry-run; assert_rc 0; assert_out 'maintenance:mode --on'
  assert_not_called podman
  run_pty --expect 'Type files=>files' -- bash "$REPO/scripts/dominara" exec files scan alice
  assert_rc 0; assert_called 'exec -u www-data nextcloud php /var/www/html/occ files:scan alice$'
}
test_occ_queries_and_errors() {
  stub podman 'case "$*" in *lastcron) exit 1 ;; esac'
  files apps; assert_rc 0; assert_called 'occ app:list'
  files cron status; assert_rc 1; assert_called 'core backgroundjobs_mode'
  files maintenance status; assert_rc 0; assert_called 'occ maintenance:mode$'
}
run_tests "$@"
