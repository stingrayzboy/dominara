#!/usr/bin/env bash
. "$(dirname "$0")/lib.sh"
. "$TESTS_DIR/lib_lifecycle.sh"

test_client_is_not_an_implicit_dependency_or_part_of_all() {
  lc_world
  mod select all --dry-run; assert_rc 0; assert_not_out qbittorrent
  mod select qbittorrent; assert_rc 0
  assert_file_has "$HOME/.config/homeserver/wizard/services.conf" 'SERVICES_ENABLED="qbittorrent"'
  assert_file_lacks "$FAKE/quadlet/qbittorrent.container" '/media/'
  assert_eq 'PublishPort=127.0.0.1:8180:8180' "$(grep '^PublishPort=' "$FAKE/quadlet/qbittorrent.container")"
}

test_custom_webui_port_follows_the_listener_and_probe() {
  run env PORT_QBITTORRENT=18180 EXPOSE_QBITTORRENT=localhost bash "$REPO/scripts/render-units.sh" print qbittorrent
  assert_rc 0; assert_out 'Environment=QBT_WEBUI_PORT=18180'
  assert_out 'PublishPort=127.0.0.1:18180:18180'; assert_out 'http://127.0.0.1:18180/'
}

test_first_login_is_private_and_never_reset_during_repair() {
  require_linux || return 0
  run_in "$(cat <<'PY'
import base64, hashlib, os, pathlib, runpy, secrets, sys
from unittest.mock import patch
os.umask(0o077)
setup = runpy.run_path(sys.argv[1])
password = secrets.token_hex(20)
with patch("sys.stdin.isatty", return_value=True), patch("getpass.getpass", return_value=password):
    setup["prepare"]("qbittorrent", "127.0.0.1", 0, False)
path = pathlib.Path.home() / "homeserver/appdata/qbittorrent/qBittorrent/qBittorrent.conf"
text = path.read_text()
assert not path.stat().st_mode & 0o077 and password not in text
salt, digest = map(base64.b64decode, text.split("@ByteArray(")[1].split(")")[0].split(":"))
assert digest == hashlib.pbkdf2_hmac("sha512", password.encode(), salt, 100000, 64)
assert "PortForwardingEnabled=false" in text and "UseUPnP=false" in text
setup["prepare"]("qbittorrent", "127.0.0.1", 0, True)
assert text == path.read_text()
path.unlink()
try:
    setup["prepare"]("qbittorrent", "127.0.0.1", 0, True)
except SystemExit as exc:
    assert "Missing credentials" in str(exc)
else:
    raise AssertionError("recreated credentials")
PY
)" python3 -I - "$REPO/lib/media-setup.py"
  assert_rc 0
}

test_removal_never_deletes_partial_or_complete_downloads() {
  lc_world; lc_install qbittorrent
  local root="$HOME/homeserver/downloads"
  mkdir -p "$root/incomplete" "$root/complete/movies" "$root/complete/tv" "$HOME/homeserver/appdata/qbittorrent"
  echo partial > "$root/incomplete/sample"
  echo finished > "$root/complete/movies/sample"
  mod remove qbittorrent --yes --delete-data --confirm-delete qbittorrent; assert_rc 0
  assert_file_has "$root/incomplete/sample" partial
  assert_file_has "$root/complete/movies/sample" finished
  assert_dir "$root/complete/tv"
  assert_no_file "$HOME/homeserver/appdata/qbittorrent"
}

test_logs_are_bounded_and_do_not_show_user_input() {
  stub journalctl 'echo "Permission denied for private-value"; echo "https://private.example/path"'
  run bash "$REPO/scripts/exec.sh" qbittorrent logs --lines 10
  assert_rc 0; assert_out "Permission denied"; assert_not_out private
  run bash "$REPO/scripts/exec.sh" qbittorrent logs --lines 201; assert_rc 2
}
run_tests "$@"
