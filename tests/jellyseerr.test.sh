#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"
. "$TESTS_DIR/lib_lifecycle.sh"

test_portal_needs_neither_local_jellyfin_nor_library_mounts() {
  require_linux || return 0; lc_world
  mod select jellyseerr; assert_rc 0
  run bash "$FAKE/scripts/bootstrap.sh" --no-start; assert_rc 0
  local unit="$HOME/.config/containers/systemd/jellyseerr.container"
  assert_eq 'Volume=%h/homeserver/appdata/jellyseerr:/app/config:Z' "$(grep '^Volume=' "$unit")"
  assert_file_has "$unit" 'Image=ghcr.io/seerr-team/seerr:'
  assert_no_file "$HOME/.config/containers/systemd/jellyfin.container"
  assert_mode "$HOME/homeserver/appdata/jellyseerr" 700
}
test_portal_refuses_automatic_adoption_of_legacy_database() {
  require_linux || return 0; lc_world
  mod select jellyseerr
  local dir="$HOME/homeserver/appdata/jellyseerr"
  mkdir -pm 700 "$dir"; echo legacy > "$dir/settings.json"
  run bash "$FAKE/scripts/bootstrap.sh" --no-start; assert_rc 1; assert_err 'existing'
  assert_file_has "$dir/settings.json" legacy
  assert_no_file "$HOME/.config/containers/systemd/jellyseerr.container"
}
test_publication_requires_completed_portal_setup() {
  require_linux || return 0; lc_world
  local dir="$HOME/homeserver/appdata/jellyseerr"
  run python3 -I "$REPO/lib/media-setup.py" jellyseerr 127.0.0.1 0 new
  assert_rc 0
  echo '{"public":{"initialized":false}}' > "$dir/settings.json"
  run python3 -I "$REPO/lib/media-setup.py" jellyseerr '' 0 installed
  assert_rc 1; assert_err localhost
  echo '{"public":{"initialized":true}}' > "$dir/settings.json"
  run python3 -I "$REPO/lib/media-setup.py" jellyseerr '' 0 installed
  assert_rc 0
}
test_removing_jellyfin_keeps_requests_and_portal_unit() {
  lc_world; lc_install jellyfin jellyseerr
  mkdir -p "$HOME/homeserver/appdata/jellyseerr"
  echo retained > "$HOME/homeserver/appdata/jellyseerr/requests"
  mod remove media --yes --delete-data --confirm-delete media; assert_rc 0
  assert_file "$UD/jellyseerr.container"
  assert_file_has "$HOME/homeserver/appdata/jellyseerr/requests" retained
}
run_tests "$@"
