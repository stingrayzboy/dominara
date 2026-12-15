#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"
nas() { run bash "$REPO/scripts/dominara" exec nas "$@"; }
test_share_names_and_failed_validation() {
  stub testparm 'printf "[Home Videos]\n  path = /srv/my movies\n"; exit "${BAD:-0}"'
  stub systemctl
  nas shares; assert_rc 0; assert_out "[Home Videos] /srv/my movies"
  export BAD=1
  nas check; assert_rc 1; assert_not_called systemctl
}
test_only_smbd_and_no_transient_disks() {
  stub sudo
  nas smart /dev/sda; assert_rc 2
  nas smart /dev/disk/by-id/../../other; assert_rc 2
  nas password; assert_rc 1; assert_not_called sudo
  run_pty --expect 'Type nas=>nas' -- bash "$REPO/scripts/dominara" exec nas restart
  assert_rc 0; assert_called 'sudo systemctl restart smbd.service$'; assert_not_called nmbd
}
run_tests "$@"
