#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"
photos() { run bash "$REPO/scripts/dominara" exec photos "$@"; }
setup() {
  mkdir -p "$HOME/.config/homeserver"
  echo fixture > "$HOME/.config/homeserver/photos.key"
  chmod 600 "$HOME/.config/homeserver/photos.key"
  stub curl 'read -r header; [ "$header" = "x-api-key: fixture" ] || exit 1
    echo "{\"name\":\"thumbnailGeneration\",\"isPaused\":true,\"statistics\":{\"waiting\":17}}"'
}
test_thumbnail_queue_and_library_scan() {
  setup
  photos thumbnails status; assert_rc 0; assert_out paused; assert_out 17
  assert_called '/api/queues/thumbnailGeneration'
  photos scan ../bad; assert_rc 2
  local id=12345678-abcd-1234-5678-123456789012
  photos scan "$id" --dry-run; assert_rc 0; assert_not_called POST
  run_pty --expect 'Type photos=>photos' -- bash "$REPO/scripts/dominara" exec photos scan "$id"
  assert_rc 0; assert_called "POST .*/libraries/$id/scan"; assert_not_called fixture
}
test_ml_is_optional_and_separate() {
  stub podman 'exit 1'
  photos restart --dry-run; assert_rc 0; assert_not_out machine-learning
  assert_out immich-database.service; assert_out immich-redis.service
  photos ml start --dry-run; assert_rc 0; assert_not_out immich-database.service
  photos scan --help; assert_rc 0; assert_out 'UUID from libraries'; assert_out 'Example:'
  assert_not_called 'podman|systemctl|curl'
  photos ml check; assert_rc 1; assert_called 'exec immich-machine-learning python3'
}
run_tests "$@"
