#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"
media() { run bash "$REPO/scripts/dominara" exec media "$@"; }
setup() {
  mkdir -p "$HOME/.config/homeserver"
  key="$HOME/.config/homeserver/media.key"
  echo fixture > "$key"; chmod 600 "$key"
  stub curl 'read -r header; [ "$header" = "X-Emby-Token: fixture" ] || exit 1
    echo '\''[{"DeviceName":"tv","TranscodingInfo":{"VideoCodec":"h264"}},{"DeviceName":"phone"}]'\'''
}
test_session_filter_uses_config_and_private_header() {
  setup
  export PORT_JELLYFIN=8787
  media transcodes; assert_rc 0; assert_out tv; assert_not_out phone; assert_out h264
  assert_called '127.0.0.1:8787/Sessions'; assert_not_called fixture
  media sessions; assert_rc 0; assert_out phone
}
test_private_key_required_and_changes_confirmed() {
  setup; chmod 644 "$key"
  media libraries; assert_rc 1; assert_err 'mode 600'
  media scan --dry-run; assert_rc 0
  media scan; assert_rc 1
  media hwaccel enable; assert_rc 1
  assert_not_called 'curl|systemctl'
}
run_tests "$@"
