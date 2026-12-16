#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"
tv() { run bash "$REPO/scripts/dominara" exec settop "$@"; }
test_audio_tool_failure_is_not_a_usage_error() {
  stub aplay 'exit 2'
  tv audio; assert_rc 1
  tv audio unexpected; assert_rc 2
}
test_display_state_and_media_health() {
  stub systemctl; stub curl 'exit "${DOWN:-0}"'
  export KODI_DRM_DIR="$SB/drm"
  mkdir -p "$KODI_DRM_DIR/card1-HDMI-A-1"
  echo disconnected > "$KODI_DRM_DIR/card1-HDMI-A-1/status"
  tv check; assert_rc 1; assert_out "No display"
  echo connected > "$KODI_DRM_DIR/card1-HDMI-A-1/status"
  tv display; assert_rc 0; assert_out 'card1-HDMI-A-1: connected'
  tv check; assert_rc 0
  export DOWN=1
  tv check; assert_rc 1
}
test_restart_leaves_media_alone() {
  stub sudo
  run_pty --expect 'Type settop=>settop' -- bash "$REPO/scripts/dominara" exec settop restart
  assert_rc 0; assert_called 'systemctl restart kodi-appliance.service$'; assert_not_called jellyfin
}
run_tests "$@"
