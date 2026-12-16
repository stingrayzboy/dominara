#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"
. "$TESTS_DIR/lib_lifecycle.sh"

test_tv_manager_is_independent_of_movies_and_client() {
  require_linux || return 0; lc_world
  mod select sonarr; assert_rc 0
  run bash "$FAKE/scripts/bootstrap.sh" --no-start; assert_rc 0
  assert_dir "$HOME/homeserver/media/tv"; assert_no_file "$HOME/homeserver/media/movies"
  assert_no_file "$HOME/homeserver/downloads"; assert_mode "$HOME/homeserver/appdata/sonarr" 700
  assert_no_file "$HOME/.config/containers/systemd/radarr.container"
}
test_external_tv_input_must_exist_and_never_grants_movie_access() {
  require_linux || return 0; lc_world
  mod select sonarr; assert_rc 0
  export SONARR_IMPORT=yes
  run bash "$FAKE/scripts/bootstrap.sh" --no-start; assert_rc 1; assert_err 'input is missing'
  mkdir -p "$HOME/homeserver/downloads/complete/tv"
  run bash "$FAKE/scripts/bootstrap.sh" --no-start; assert_rc 0
  local f="$HOME/.config/containers/systemd/sonarr.container.d/50-config.conf"
  assert_file_has "$f" 'Volume=%h/homeserver/downloads/complete/tv:/downloads/complete/tv:ro'
  assert_file_lacks "$f" movies
}
test_tv_manager_cannot_delete_user_episodes() {
  lc_world; lc_install sonarr
  local tv="$HOME/homeserver/media/tv"
  mkdir -p "$tv"; echo episode > "$tv/episode.mkv"
  mod remove sonarr --yes --delete-data --confirm-delete sonarr; assert_rc 0
  assert_file_has "$tv/episode.mkv" episode
}
run_tests "$@"
