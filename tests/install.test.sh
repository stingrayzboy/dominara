#!/usr/bin/env bash
# Test signed GitHub release assets using generated, disposable Ed25519 keys.
. "$(dirname "$0")/lib.sh"
require_cmd curl || exit 0
require_cmd openssl || exit 0
V=2.0
prepare_test_installer() {
  if [ ! -f "$SB/test-signing.key" ]; then
    openssl genpkey -algorithm ED25519 -out "$SB/test-signing.key" >/dev/null 2>&1 || return 1
    openssl pkey -in "$SB/test-signing.key" -pubout -out "$SB/test-signing.pub" >/dev/null 2>&1 || return 1
  fi
  cp "$SB/test-signing.pub" "$FAKE/config/release-ed25519-2026-12-29.pub"
  python3 - "$REPO/install.sh" "$SB/install.sh" "$SB/test-signing.pub" <<'PY'
from pathlib import Path
import sys
source, target, key_path = map(Path, sys.argv[1:])
s = source.read_text()
key = key_path.read_text().rstrip()
start = '# BEGIN PINNED RELEASE PUBLIC KEY\n'
end = '# END PINNED RELEASE PUBLIC KEY'
if s.count(start) != 1 or s.count(end) != 1:
    raise SystemExit('pinned key markers missing or duplicated')
before, rest = s.split(start, 1)
_, after = rest.split(end, 1)
body = "cat <<'DOMINARA_RELEASE_PUBLIC_KEY'\n" + key + "\nDOMINARA_RELEASE_PUBLIC_KEY"
Path(target).write_text(before + start + body + '\n' + end + after)
PY
}
sign_fixture() {
  RELEASE_SIGNING_PRIVATE_KEY="$(cat "$SB/test-signing.key")" \
    bash "$FAKE/scripts/sign-release-assets.sh" "$SB/rel/homeserver-$V.tar.gz" "$SB/rel" >/dev/null
}
rel() {
  archive "v$V" || return
  mkdir -p "$SB/rel"
  cp "$SB/arch-v$V.tar.gz" "$SB/rel/homeserver-$V.tar.gz"
  prepare_test_installer || return
  sign_fixture || return
  api "v$V"
}
I() { run env HS_API_URL="file://$SB/api.json" HS_BASE_URL="file://$SB/rel" HS_ARCHIVE_URL="file://$SB/none.tar.gz" HS_DEST="$SB/dest" HS_BIN_DIR="$SB/bin" bash "$SB/install.sh" "$@"; }
api() { printf '{\n  "url": "x",\n  "tag_name": "%s",\n  "name": "%s"\n}\n' "$1" "$1" > "$SB/api.json"; }
archive() { mkrepo; cp "$REPO/install.sh" "$FAKE/"; printf '#!/usr/bin/env bash\necho "wizard started: $*"\n' > "$FAKE/scripts/dominara"; chmod +x "$FAKE/scripts/dominara"; mkdir -p "$SB/a/homeserver-${1#v}"; cp -R "$FAKE/." "$SB/a/homeserver-${1#v}/"; tar -C "$SB/a" -czf "$SB/arch-$1.tar.gz" "homeserver-${1#v}"; }

# ---- signed release success and failure paths ----
test_the_installer_authenticates_before_unpacking_and_links_the_command() {
  rel; I --no-wizard; assert_rc 0; assert_out "Latest published release: v$V"; assert_out 'Release signature, expiry and signed checksum verified:'; assert_out "Unpacked into $SB/dest"; assert_eq "v$V" "$(cat "$SB/dest/.release-version")"; [ -x "$SB/dest/scripts/dominara" ] || _fail "not unpacked"
  [ -L "$SB/bin/dominara" ] || _fail "the command was not linked"; assert_out "The command is now:  dominara"; assert_not_out "wizard started"
}
test_the_printed_checksum_matches_the_signed_manifest() {
  rel; I --no-wizard; assert_out "$(awk -v f="homeserver-$V.tar.gz" '$2==f {print $1}' "$SB/rel/SHA256SUMS")"
}
test_a_tampered_archive_signature_is_refused_before_unpacking() {
  rel; echo tampered >> "$SB/rel/homeserver-$V.tar.gz"; I --no-wizard; assert_rc 1; assert_err 'archive signature'; assert_err 'Nothing else was changed.'; [ ! -e "$SB/dest" ] || _fail "something was unpacked"
}
test_a_tampered_manifest_signature_is_refused_before_unpacking() {
  rel; echo '# changed' >> "$SB/rel/SHA256SUMS"; I --no-wizard; assert_rc 1; assert_err 'SHA256SUMS signature'; [ ! -e "$SB/dest" ] || _fail "something was unpacked"
}
test_missing_signature_material_fails_closed_without_github_archive_fallback() {
  archive v9.9; prepare_test_installer; api v9.9; I --no-wizard; assert_rc 1; assert_err 'signed archive'; [ ! -e "$SB/dest" ] || _fail "something was unpacked"
}
test_missing_detached_signature_fails_closed() {
  rel; rm "$SB/rel/SHA256SUMS.sig"; I --no-wizard; assert_rc 1; assert_err 'SHA256SUMS signature'; [ ! -e "$SB/dest" ] || _fail "something was unpacked"
}
test_missing_openssl_fails_with_an_actionable_error_before_download() {
  rel; local noopenssl bash_bin; restricted_path env id uname tar curl sha256sum cat cut tr tail head grep sed; noopenssl="$PATH"; bash_bin="$(PATH="$ORIG_PATH" command -v bash)"; run env PATH="$noopenssl" HS_API_URL="file://$SB/api.json" HS_BASE_URL="file://$SB/rel" HS_DEST="$SB/dest" HS_BIN_DIR="$SB/bin" "$bash_bin" "$SB/install.sh" --no-wizard; assert_rc 1; assert_err 'openssl is required to verify the release signature'; [ ! -e "$SB/dest" ] || _fail "something was unpacked"
}
test_expired_signed_manifest_is_refused() {
  rel
  sed 's/^# Expires: .*/# Expires: 2000-01-01T00:00:00Z/' "$SB/rel/SHA256SUMS" > "$SB/rel/S2"
  mv "$SB/rel/S2" "$SB/rel/SHA256SUMS"
  openssl pkeyutl -sign -rawin -inkey "$SB/test-signing.key" -in "$SB/rel/SHA256SUMS" -out "$SB/rel/SHA256SUMS.sig" >/dev/null 2>&1
  I --no-wizard; assert_rc 1; assert_err 'expired at 2000-01-01T00:00:00Z'; [ ! -e "$SB/dest" ] || _fail "something was unpacked"
}
test_untrusted_signing_key_is_refused() {
  rel
  openssl genpkey -algorithm ED25519 -out "$SB/other.key" >/dev/null 2>&1
  openssl pkeyutl -sign -rawin -inkey "$SB/other.key" -in "$SB/rel/SHA256SUMS" -out "$SB/rel/SHA256SUMS.sig" >/dev/null 2>&1
  I --no-wizard; assert_rc 1; assert_err 'SHA256SUMS signature'; [ ! -e "$SB/dest" ] || _fail "something was unpacked"
}
test_signer_refuses_private_key_that_does_not_match_the_pinned_public_key() {
  rel; openssl genpkey -algorithm ED25519 -out "$SB/other.key" >/dev/null 2>&1; run env RELEASE_SIGNING_PRIVATE_KEY="$(cat "$SB/other.key")" bash "$FAKE/scripts/sign-release-assets.sh" "$SB/rel/homeserver-$V.tar.gz" "$SB/other-output"; assert_rc 1; assert_err 'does not match trusted public key'; [ ! -e "$SB/other-output/SHA256SUMS.sig" ] || _fail "signer created a signature with an untrusted key"
}
test_a_validly_signed_but_mismatched_manifest_is_refused() {
  rel
  awk -v f="homeserver-$V.tar.gz" '$2==f {printf "%064d  %s\n", 0, f; next} {print}' "$SB/rel/SHA256SUMS" > "$SB/rel/S2"
  mv "$SB/rel/S2" "$SB/rel/SHA256SUMS"
  openssl pkeyutl -sign -rawin -inkey "$SB/test-signing.key" -in "$SB/rel/SHA256SUMS" -out "$SB/rel/SHA256SUMS.sig" >/dev/null 2>&1
  I --no-wizard; assert_rc 1; assert_err 'does not match its signed checksum'; [ ! -e "$SB/dest" ] || _fail "something was unpacked"
}
test_a_user_checksum_is_additional_and_cannot_override_signature_verification() {
  rel; I --no-wizard --sha256 0000000000000000000000000000000000000000000000000000000000000000; assert_rc 1; assert_err 'does not match the checksum you gave'; [ ! -e "$SB/dest" ] || _fail "unpacked"
  I --no-wizard --sha256 "$(awk -v f="homeserver-$V.tar.gz" '$2==f {print $1}' "$SB/rel/SHA256SUMS")"; assert_rc 0; assert_out 'user checksum also matched'
}

# ---- installer ownership and command-line behavior ----
test_it_will_not_run_as_root() { rel; stub id 'echo 0'; I --no-wizard; assert_rc 1; assert_err 'do not run this as root'; [ ! -e "$SB/dest" ] || _fail 'unpacked as root'; }
test_a_folder_it_did_not_make_is_never_touched() { rel; mkdir -p "$SB/dest/.git"; echo mine > "$SB/dest/notes.txt"; I --no-wizard; assert_rc 1; assert_err 'was not made by this installer'; assert_eq mine "$(cat "$SB/dest/notes.txt")"; }
test_an_earlier_release_is_moved_aside_and_user_data_is_never_in_it() {
  rel; I --no-wizard; assert_rc 0; mkdir -p "$HOME/.config/homeserver" "$HOME/homeserver/media"; echo 'X=1' > "$HOME/.config/homeserver/host.conf"; echo film > "$HOME/homeserver/media/a.mkv"
  V=2.1; rel; I --no-wizard; assert_rc 0; assert_out "moved to $SB/dest.before-v$V-"; assert_eq "v$V" "$(cat "$SB/dest/.release-version")"; assert_eq '1' "$(ls -d "$SB"/dest.before-* | wc -l | tr -d ' ')"; assert_eq 'X=1' "$(cat "$HOME/.config/homeserver/host.conf")"; assert_eq film "$(cat "$HOME/homeserver/media/a.mkv")"
}
test_updating_to_the_same_release_does_not_move_or_replace_it() { rel; I --no-wizard; assert_rc 0; I --no-wizard; assert_rc 0; assert_out "already has release v$V"; local old; for old in "$SB"/dest.before-*; do [ ! -e "$old" ] || _fail 'same release was moved aside'; done; assert_eq "v$V" "$(cat "$SB/dest/.release-version")"; }
test_with_a_keyboard_the_guided_setup_starts_and_a_pipe_returns_the_keyboard() {
  rel; run_pty --timeout 20 -- env HS_API_URL="file://$SB/api.json" HS_BASE_URL="file://$SB/rel" HS_DEST="$SB/dest" HS_BIN_DIR="$SB/bin" bash "$SB/install.sh"; assert_rc 0; assert_out 'Starting the guided setup'; assert_out 'wizard started: wizard'
  rm -rf "$SB/dest"; run setsid -w bash -c "cat '$SB/install.sh' | env HS_API_URL='file://$SB/api.json' HS_BASE_URL='file://$SB/rel' HS_DEST='$SB/dest' HS_BIN_DIR='$SB/bin' bash -s"; assert_rc 0; assert_out 'There is no keyboard to ask you questions with'
}
test_help_unknown_options_and_shell_syntax() { run bash "$REPO/install.sh" --help; assert_rc 0; assert_out 'one-line installer'; assert_out '--no-wizard'; run bash "$REPO/install.sh" --nope; assert_rc 2; assert_err 'unknown option'; bash -n "$REPO/install.sh" || _fail syntax; bash -n "$REPO/scripts/sign-release-assets.sh" || _fail 'signer syntax'; if command -v shellcheck >/dev/null 2>&1; then run shellcheck -s bash "$REPO/install.sh" "$REPO/scripts/sign-release-assets.sh"; assert_rc 0; fi; }
test_a_named_release_is_used_instead_of_latest() { api v9.9; rel; run env HS_API_URL="file://$SB/api.json" HS_BASE_URL="file://$SB/rel" HS_DEST="$SB/dest" HS_BIN_DIR="$SB/bin" bash "$SB/install.sh" --no-wizard --version v$V; assert_rc 0; assert_out "release v$V"; assert_not_out 'Asking GitHub'; }
test_no_release_or_no_connection_is_explained_without_changes() { printf '{"message":"Not Found"}\n' > "$SB/api.json"; run env HS_API_URL="file://$SB/api.json" HS_DEST="$SB/dest" HS_BIN_DIR="$SB/bin" bash "$REPO/install.sh" --no-wizard; assert_rc 1; assert_err 'did not name a latest release'; run env HS_API_URL="file://$SB/missing.json" HS_DEST="$SB/dest" HS_BIN_DIR="$SB/bin" bash "$REPO/install.sh" --no-wizard; assert_rc 1; assert_err 'could not ask GitHub'; [ ! -e "$SB/dest" ] || _fail 'something was created'; }
test_an_invalid_release_name_is_refused() { run env HS_DEST="$SB/dest" HS_BIN_DIR="$SB/bin" bash "$REPO/install.sh" --no-wizard --version banana; assert_rc 1; assert_err 'does not look like a release name'; }
run_tests "$@"
