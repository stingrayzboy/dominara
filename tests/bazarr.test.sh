#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"
. "$TESTS_DIR/lib_lifecycle.sh"

test_only_requested_subtitle_libraries_are_writable() {
  local mode
  for mode in none movies tv both; do
    run env BAZARR_LIBRARIES="$mode" bash "$REPO/scripts/render-units.sh" print bazarr
    assert_rc 0; assert_not_out downloads
    case "$mode" in movies|both) assert_out '/media/movies:/media/movies:rw' ;; *) assert_not_out '/media/movies' ;; esac
    case "$mode" in tv|both) assert_out '/media/tv:/media/tv:rw' ;; *) assert_not_out '/media/tv' ;; esac
  done
}
test_subtitle_removal_keeps_both_libraries() {
  lc_world; lc_install bazarr
  export BAZARR_LIBRARIES=both
  local dir="$HOME/homeserver/media"
  mkdir -p "$dir/movies" "$dir/tv"
  echo existing > "$dir/movies/title.srt"; echo added > "$dir/tv/episode.srt"
  mod remove bazarr --delete-data --confirm-delete bazarr --yes; assert_rc 0
  assert_file_has "$dir/movies/title.srt" existing; assert_file_has "$dir/tv/episode.srt" added
}
test_new_subtitle_service_needs_private_authentication() {
  require_linux || return 0; lc_world
  mod select bazarr; assert_rc 0
  run bash "$FAKE/scripts/bootstrap.sh" --no-start
  assert_rc 1; assert_err 'interactive terminal'
  assert_no_file "$HOME/.config/containers/systemd/bazarr.container"
}
test_subtitle_login_survives_repair_and_refuses_disabled_auth() {
  require_linux || return 0
  run_in "$(cat <<'PY'
import os, pathlib, runpy, secrets, sys
from unittest.mock import patch
os.umask(0o077)
prepare = runpy.run_path(sys.argv[1])["prepare"]
value = secrets.token_urlsafe(24)
with patch("sys.stdin.isatty", return_value=True), patch("getpass.getpass", return_value=value):
    prepare("bazarr", "127.0.0.1", 0, False)
config = pathlib.Path.home() / "homeserver/appdata/bazarr/config/config.yaml"
saved = config.read_text()
assert value not in saved and "pbkdf2:sha256:" in saved
prepare("bazarr", "127.0.0.1", 0, True)
assert config.read_text() == saved
config.write_text(saved.replace("type: basic", "type: null"))
try:
    prepare("bazarr", "", 0, True)
except SystemExit as error:
    assert "login" in str(error)
else:
    raise AssertionError("allowed unauthenticated setup")
PY
)" python3 -I - "$REPO/lib/media-setup.py"
  assert_rc 0
}
test_absent_managers_do_not_install_themselves() {
  lc_world; mod select bazarr
  assert_file_has "$HOME/.config/homeserver/wizard/services.conf" 'SERVICES_ENABLED="bazarr"'
  assert_out 'services: bazarr'
}
run_tests "$@"
