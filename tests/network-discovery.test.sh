#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"

test_workstation_cli_finds_neighbors_saves_macs_and_checks_selected_ssh_addresses() {
  run python3 -B "$TESTS_DIR/network-discovery.py"
  assert_rc 0
}

run_tests "$@"
