#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"
. "$(dirname "$0")/lib_lifecycle.sh"

test_discovery_and_http() {
  stub systemctl 'if [ "$1" = --user ]; then cat "$HOME/running"; else [ "$COCKPIT_ACTIVE" = yes ]; fi'
  run python3 -B "$TESTS_DIR/homepage.py"
  assert_rc 0
}

test_homepage_commands_check_the_page_and_scope_the_restart() {
  mkrepo
  stub curl 'echo "<html>unrelated server</html>"'
  run bash "$FAKE/scripts/dominara" exec homepage check
  assert_rc 1; assert_err unavailable
  stub curl 'echo "<html data-homepage>"'
  run bash "$FAKE/scripts/dominara" exec homepage check
  assert_rc 0; assert_out ready
  run bash "$FAKE/scripts/dominara" exec homepage restart --dry-run
  assert_rc 0; assert_out "homeserver-homepage.socket homeserver-homepage.service"
  assert_not_called "sudo|systemctl"
}

test_busy_port_prevents_install() {
  mkrepo
  stub sudo 'exit 99'
  stub systemctl 'exit 3'
  stub ss 'echo "LISTEN 0 32 0.0.0.0:80"'
  run bash "$FAKE/scripts/setup-homepage.sh"
  assert_rc 1; assert_err "Port 80 is already in use"; assert_not_called sudo
}

test_removal_only_touches_the_launcher() {
  lc_sys_world
  sys_put /etc/systemd/system/homeserver-homepage.socket
  sys_put /etc/systemd/system/homeserver-homepage.service
  sys_put /usr/local/lib/homeserver-homepage/server.py
  sys_put /usr/local/lib/other/server.py
  printf '%s\n' homeserver-homepage.socket homeserver-homepage.service > "$SB/sysunits"
  mod adopt --source installer
  mod remove homepage --yes; assert_rc 0
  assert_no_file "$SR/etc/systemd/system/homeserver-homepage.socket"
  assert_no_file "$SR/etc/systemd/system/homeserver-homepage.service"
  assert_no_file "$SR/usr/local/lib/homeserver-homepage"
  assert_file "$SR/usr/local/lib/other/server.py"
  assert_called 'disable --now homeserver-homepage.socket'
  assert_not_called 'apt-get|disable --now cockpit'
}

run_tests "$@"
