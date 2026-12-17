#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"
. "$TESTS_DIR/lib_lifecycle.sh"

test_indexer_has_only_private_state_and_no_provider_defaults() {
  require_linux || return 0; lc_world
  mod select prowlarr; assert_rc 0
  run bash "$FAKE/scripts/bootstrap.sh" --no-start; assert_rc 0
  assert_no_file "$HOME/homeserver/downloads"; assert_no_file "$HOME/homeserver/media"
  assert_mode "$HOME/homeserver/appdata/prowlarr" 700
  assert_eq "" "$(ls -A "$HOME/homeserver/appdata/prowlarr")"
  assert_eq 'Volume=%h/homeserver/appdata/prowlarr:/config:Z' "$(grep '^Volume=' "$HOME/.config/containers/systemd/prowlarr.container")"
}
test_restart_only_targets_the_indexer() {
  stub systemctl
  run bash "$REPO/scripts/exec.sh" prowlarr restart --dry-run
  assert_rc 0; assert_out 'restart prowlarr.service'; assert_not_out 'radarr'; assert_not_called '^systemctl'
}
test_readiness_does_not_claim_a_working_provider() {
  stub systemctl; stub podman 'exit 1'
  run bash "$REPO/scripts/exec.sh" prowlarr check; assert_rc 1; assert_err "not ready"
  stub podman
  run bash "$REPO/scripts/exec.sh" prowlarr check; assert_rc 0; assert_out 'integrations unverified'
}
run_tests "$@"
