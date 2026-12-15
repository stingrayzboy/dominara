#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"
console_cli() { run bash "$REPO/scripts/dominara" exec console "$@"; }
test_health_requires_socket_and_ping() {
  stub systemctl 'exit "${INACTIVE:-0}"'
  stub curl 'echo "{\"service\":\"cockpit\"}"'
  export INACTIVE=1
  console_cli check; assert_rc 1; assert_not_called curl
  unset INACTIVE
  console_cli check; assert_rc 0
  assert_called 'is-active --quiet cockpit.socket'; assert_called 'https://127.0.0.1:9091/ping'
}
test_only_cockpit_sessions_shown() {
  stub loginctl 'exit 2'
  console_cli sessions; assert_rc 1
  stub loginctl 'case "$*" in
    list-sessions*) printf "1 user\n2 user\n" ;;
    *"1 -p Service"*) echo sshd ;;
    *"2 -p Service"*) echo cockpit ;;
    *) echo State=active ;;
  esac'
  console_cli sessions; assert_rc 0; assert_out 'Session 2'; assert_not_out 'Session 1'
}
run_tests "$@"
