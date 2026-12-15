#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"
remote() { run bash "$REPO/scripts/dominara" exec remote "$@"; }
test_daemon_can_run_while_disconnected() {
  stub systemctl
  stub tailscale 'printf "{\"BackendState\":\"%s\"}" "$STATE"'
  export STATE=NeedsLogin
  remote check; assert_rc 1; assert_out NeedsLogin
  export STATE=Running
  remote check; assert_rc 0
}
test_no_service_shortcut_or_ssh_disconnect() {
  stub sudo
  remote stop; assert_rc 2
  export SSH_CONNECTION='fd7a:115c:a1e0::1 1000 fd7a:115c:a1e0::2 22'
  remote disconnect; assert_rc 1; assert_err SSH
  unset SSH_CONNECTION SSH_CLIENT SSH_TTY
  remote disconnect --dry-run; assert_rc 0; assert_not_called sudo
  remote "disconnect --dry-run"; assert_rc 2
  remote connect --dry-run extra; assert_rc 2
  stub tty 'echo /dev/pts/3'
  remote disconnect; assert_rc 1; assert_err 'verified local'
  stub tty 'echo /dev/tty2'
  stub loginctl 'echo yes'
  remote disconnect; assert_rc 1; assert_not_called sudo
  stub loginctl 'case "$*" in *Remote*) echo no ;; *TTY*) echo tty2 ;; esac'
  run_pty --expect 'Type remote=>remote' -- bash "$REPO/scripts/dominara" exec remote disconnect
  assert_rc 0; assert_called 'sudo tailscale down'; assert_not_called logout
}
run_tests "$@"
