#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"
. "$TESTS_DIR/lib_lifecycle.sh"

test_movies_alone_do_not_create_staging_or_tv() {
  require_linux || return 0; lc_world
  mod select radarr; assert_rc 0
  run bash "$FAKE/scripts/bootstrap.sh" --no-start; assert_rc 0
  assert_dir "$HOME/homeserver/media/movies"
  assert_no_file "$HOME/homeserver/media/tv"
  assert_no_file "$HOME/homeserver/downloads"
  assert_mode "$HOME/homeserver/appdata/radarr" 700
  assert_file "$HOME/.config/containers/systemd/media-apps.network"
  assert_no_file "$HOME/.config/containers/systemd/jellyfin.container"
}

test_movies_import_is_explicit_and_read_only() {
  run env RADARR_IMPORT=yes PORT_RADARR=17878 bash "$REPO/scripts/render-units.sh" print radarr
  assert_rc 0; assert_out 'PublishPort=127.0.0.1:17878:7878'
  assert_out 'Volume=%h/homeserver/downloads/complete/movies:/downloads/complete/movies:ro'
  assert_not_out '/complete/tv'
}

test_unconfigured_manager_cannot_be_published_to_the_lan() {
  require_linux || return 0; lc_world
  mod select radarr; assert_rc 0
  run env EXPOSE_RADARR=lan bash "$FAKE/scripts/bootstrap.sh" --no-start
  assert_rc 1; assert_err "localhost"
  assert_no_file "$HOME/.config/containers/systemd/radarr.container"
}

test_movie_removal_retains_the_movie_and_subtitles() {
  lc_world; lc_install radarr
  local m="$HOME/homeserver/media/movies"
  mkdir -p "$m"; echo sample > "$m/test.mkv"; echo caption > "$m/test.srt"
  mod remove radarr --yes --delete-data --confirm-delete radarr; assert_rc 0
  assert_file_has "$m/test.mkv" sample; assert_file_has "$m/test.srt" caption
}

test_media_owner_cannot_delete_movies_while_radarr_borrows_the_library() {
  lc_world; lc_install jellyfin radarr
  local m="$HOME/homeserver/media/movies"
  mkdir -p "$m"; echo sample > "$m/test.mkv"; echo caption > "$m/test.srt"
  mod remove media --yes --delete-data --confirm-delete media; assert_rc 0
  assert_out 'kept borrowed path'; assert_file_has "$m/test.mkv" sample; assert_file_has "$m/test.srt" caption
  mod remove radarr --yes --delete-data --confirm-delete radarr; assert_rc 0
  assert_file_has "$m/test.mkv" sample; assert_file_has "$m/test.srt" caption
}

test_removing_radarr_first_leaves_the_media_library_for_media_owner() {
  lc_world; lc_install jellyfin radarr
  local m="$HOME/homeserver/media/movies"
  mkdir -p "$m"; echo sample > "$m/test.mkv"; echo caption > "$m/test.srt"
  mod remove radarr --yes --delete-data --confirm-delete radarr; assert_rc 0
  assert_file_has "$m/test.mkv" sample; assert_file_has "$m/test.srt" caption
  RM media; assert_rc 0
  assert_file_has "$m/test.mkv" sample; assert_file_has "$m/test.srt" caption
}
run_tests "$@"
