#!/usr/bin/env bash
# The one-line installer. It does only this, and says so before it starts:
#   1. checks this is a supported system and that you are not root
#   2. asks GitHub which release is the latest (the one published on the project's Releases page) and downloads that one release, never the moving main branch
#   3. verifies the pinned release signature and expiry, then checks the signed SHA256SUMS and any checksum you give it
#   4. unpacks it into ~/homeserver-config (an earlier release there is moved aside, never your settings or data: those live elsewhere)
#   5. puts the management command on your PATH (no root) and starts the guided setup
# To read it before running it (safer):  wget -O install.sh <this file's address>; less install.sh; bash install.sh
# A release is installable after the signing workflow verifies and uploads its assets.
#   options (or the environment variable in brackets): --no-wizard (do not start the setup)   --dest DIR (HS_DEST)
#   --version X (HS_VERSION: a release other than the latest, for example v2.0)   --sha256 HEX (HS_SHA256: the checksum from the release page, checked too)
#   HS_API_URL and HS_BASE_URL point it at other places (tests do)
# It needs bash, tar, openssl, sha256sum, and wget or curl. It asks for sudo only when a step needs it, and says why first.
set -euo pipefail
REPO="stingrayzboy/dominara"
REL="${HS_VERSION:-}"; DEST="${HS_DEST:-$HOME/homeserver-config}"; WIZARD=1; EXPECT="${HS_SHA256:-}"
API="${HS_API_URL:-https://api.github.com/repos/$REPO/releases/latest}"
while [ $# -gt 0 ]; do
  case "$1" in
    --no-wizard) WIZARD=0 ;; --version) REL="$2"; shift ;; --dest) DEST="$2"; shift ;; --sha256) EXPECT="$2"; shift ;;
    -h|--help) awk 'NR>1 && /^#/ {sub(/^# ?/,""); print; next} NR>1 {exit}' "$0"; exit 0 ;;
    *) echo "unknown option: $1 (try --help)" >&2; exit 2 ;;
  esac; shift
done
say() { printf '%s\n' "$*"; }; die() { printf '\nStopped: %s\nNothing else was changed.\n' "$*" >&2; exit 1; }
fetch() { # fetch URL FILE [fresh]
  if command -v curl >/dev/null 2>&1; then
    if [ "${3:-}" = fresh ]; then curl -fsSL -H 'Cache-Control: no-cache' -H 'Pragma: no-cache' -o "$2" "$1"
    else curl -fsSL -o "$2" "$1"; fi
  elif command -v wget >/dev/null 2>&1; then
    if [ "${3:-}" = fresh ]; then wget -q --header='Cache-Control: no-cache' --header='Pragma: no-cache' -O "$2" "$1"
    else wget -q -O "$2" "$1"; fi
  else return 127; fi
}

# ---- 1. is this a place it can work? ----
[ "$(id -u)" != 0 ] || die "do not run this as root. Run it as your normal user (it uses sudo only where needed)."
case "$(uname -s)" in Linux) ;; *) die "this is for Ubuntu Server (Linux). This computer reports $(uname -s)." ;; esac
case "$(uname -m)" in x86_64) ;; *) say "Note: this computer is $(uname -m). The tools are tested on x86-64 PCs only; you can continue, but expect surprises." ;; esac
# (read in a sub-shell: /etc/os-release defines VERSION and other names of its own, which must not leak into this script)
if [ -r /etc/os-release ]; then
  # shellcheck source=/dev/null
  os_id="$(. /etc/os-release 2>/dev/null; printf '%s' "${ID:-}")"
  # shellcheck source=/dev/null
  os_name="$(. /etc/os-release 2>/dev/null; printf '%s' "${PRETTY_NAME:-}")"
  [ "$os_id" = ubuntu ] || say "Note: this is ${os_name:-not Ubuntu}. The tools are tested on Ubuntu Server only."
fi
command -v tar >/dev/null 2>&1 || die "tar is missing (sudo apt install tar)."
command -v openssl >/dev/null 2>&1 || die "openssl is required to verify the release signature (sudo apt install openssl). Nothing was downloaded or changed."
command -v sha256sum >/dev/null 2>&1 || die "sha256sum is required to verify the release (sudo apt install coreutils)."
command -v curl >/dev/null 2>&1 || command -v wget >/dev/null 2>&1 || die "neither wget nor curl is installed (sudo apt install wget)."
# ---- never touch a development checkout or something that is not ours ----
if [ -e "$DEST" ]; then
  [ -f "$DEST/.release-version" ] || die "$DEST already exists and was not made by this installer (a git checkout, or your own folder). It was left alone. Choose another place with --dest."
fi
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT

# ---- 2. which release? the latest one on the project's Releases page, unless you named one ----
if [ -z "$REL" ]; then
  say "Asking GitHub for the latest release ..."
  fetch "$API" "$tmp/latest.json" fresh || die "could not ask GitHub for the latest release ($API). Is this computer online? Or name a release with --version v2.0."
  REL="$(sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' "$tmp/latest.json" | head -1)"
  [ -n "$REL" ] || die "GitHub did not name a latest release. Has one been published on https://github.com/$REPO/releases ? Or name one with --version."
fi
case "$REL" in v[0-9]*|[0-9]*) ;; *) die "\"$REL\" does not look like a release name (for example v2.0)." ;; esac
case "$REL" in [0-9]*) TAG="v$REL" ;; *) TAG="$REL" ;; esac
say "Latest published release: $TAG."
if [ "$WIZARD" = 0 ] && [ "$(cat "$DEST/.release-version" 2>/dev/null || true)" = "$TAG" ]; then
  say "$DEST already has release $TAG. No files were changed."
  exit 0
fi
BASE="${HS_BASE_URL:-https://github.com/$REPO/releases/download/$TAG}"
say "This will install release $TAG of the home server tools into $DEST."
say "It does not need root; it will ask for your password later only for steps that need it, and say why first."
say ""

# ---- 3. download and authenticate before unpacking ----
file="homeserver-${TAG#v}.tar.gz"
say "Downloading the signed archive and release manifest ..."
fetch "$BASE/$file" "$tmp/$file" || die "the signed archive for $TAG is missing or could not be downloaded. This release cannot be installed until its maintainer publishes signed assets."
fetch "$BASE/$file.sig" "$tmp/$file.sig" || die "the archive signature for $TAG is missing or could not be downloaded. Refusing this release."
fetch "$BASE/SHA256SUMS" "$tmp/SHA256SUMS" || die "the signed SHA256SUMS manifest for $TAG is missing or could not be downloaded. Refusing this release."
fetch "$BASE/SHA256SUMS.sig" "$tmp/SHA256SUMS.sig" || die "the SHA256SUMS signature for $TAG is missing or could not be downloaded. Refusing this release."

# Trusted public keys are pinned in this installer, never taken from release assets.
# Add a new case during a reviewed key rotation; keep the old case while its signatures remain valid.
trusted_release_key() {
  case "$1" in
    release-ed25519-2026-12-29)
      # BEGIN PINNED RELEASE PUBLIC KEY
      cat <<'DOMINARA_RELEASE_PUBLIC_KEY'
-----BEGIN PUBLIC KEY-----
MCowBQYDK2VwAyEAycK1waSLF8RsjzdpaEL7UO80b6l2NJHVMqOibOHbw3c=
-----END PUBLIC KEY-----
DOMINARA_RELEASE_PUBLIC_KEY
      # END PINNED RELEASE PUBLIC KEY
      ;;
    *) return 1 ;;
  esac
}
key_id="$(sed -n 's/^# Key-ID: //p' "$tmp/SHA256SUMS")"
[ "$(grep -c '^# Key-ID: ' "$tmp/SHA256SUMS" || true)" = 1 ] || die "the signed manifest has a missing or duplicate signing key ID. Refusing this release."
trusted_release_key "$key_id" > "$tmp/release-signing.pub" || die "the signed manifest names an untrusted release key ($key_id). Refusing this release."
openssl pkeyutl -verify -rawin -pubin -inkey "$tmp/release-signing.pub" -in "$tmp/SHA256SUMS" -sigfile "$tmp/SHA256SUMS.sig" >/dev/null 2>&1 || die "the SHA256SUMS signature for $TAG is invalid or untrusted. The archive was not unpacked."
expires="$(sed -n 's/^# Expires: //p' "$tmp/SHA256SUMS")"
[ "$(grep -c '^# Expires: ' "$tmp/SHA256SUMS" || true)" = 1 ] || die "the signed manifest has a missing or duplicate expiry. Refusing this release."
case "$expires" in [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z) ;; *) die "the signed manifest expiry is malformed. Refusing this release." ;; esac
expiry_epoch="$(date -u -d "$expires" +%s 2>/dev/null)" || die "the signed manifest expiry could not be checked. Refusing this release."
now_epoch="$(date -u +%s)"
[ "$expiry_epoch" -gt "$now_epoch" ] || die "the signature metadata for $TAG expired at $expires. Ask the maintainer to publish a current signed release."
openssl pkeyutl -verify -rawin -pubin -inkey "$tmp/release-signing.pub" -in "$tmp/$file" -sigfile "$tmp/$file.sig" >/dev/null 2>&1 || die "the archive signature for $TAG is invalid or untrusted. The archive was not unpacked."
want="$(awk -v f="$file" '$2==f || $2=="*"f {print $1}' "$tmp/SHA256SUMS")"
[ "$(awk -v f="$file" '$2==f || $2=="*"f {n++} END {print n+0}' "$tmp/SHA256SUMS")" = 1 ] || die "the signed checksum manifest does not list exactly one checksum for $file."
case "$want" in *[!0-9a-fA-F]*|'') die "the signed checksum for $file is malformed." ;; esac
[ "${#want}" -eq 64 ] || die "the signed checksum for $file is malformed."
got="$(sha256sum "$tmp/$file" | awk '{print $1}')"
[ "$got" = "$want" ] || die "the archive does not match its signed checksum (expected $want, got $got). It was not unpacked."
[ -z "$EXPECT" ] || [ "$EXPECT" = "$got" ] || die "the download does not match the checksum you gave (you gave $EXPECT, it is $got). It was not unpacked."
if [ -n "$EXPECT" ]; then say "Signature, expiry and signed checksum verified; user checksum also matched: $got"
else say "Release signature, expiry and signed checksum verified: $got"; fi
# ---- 4. unpack ----
mkdir -p "$tmp/new"; tar -xzf "$tmp/$file" -C "$tmp/new" --strip-components=1 || die "the download could not be unpacked."
[ -x "$tmp/new/scripts/dominara" ] || die "the download does not look like this project (no scripts/dominara)."
printf '%s\n' "$TAG" > "$tmp/new/.release-version"
if [ -e "$DEST" ]; then old="$DEST.before-$TAG-$(date +%Y%m%d%H%M%S)"; mv "$DEST" "$old"; say "The earlier release was moved to $old (your settings and data are not in it)."; fi
mkdir -p "$(dirname "$DEST")"; mv "$tmp/new" "$DEST"
if [ -t 1 ]; then "$DEST/scripts/dominara" logo 2>/dev/null || true; fi   # the logo, once, on the first run (on a terminal only)
say "Unpacked into $DEST"
# ---- 5. the command, and the wizard ----
"$DEST/scripts/install-command.sh"
if [ "$WIZARD" = 1 ]; then
  say ""; say "Starting the guided setup. Nothing is installed until you say so at the end."
  # this script arrived on standard input when run as a one-liner, so the wizard is given the keyboard back
  if [ -t 0 ]; then exec "$DEST/scripts/dominara" wizard; elif { : < /dev/tty; } 2>/dev/null; then exec "$DEST/scripts/dominara" wizard < /dev/tty; else say "There is no keyboard to ask you questions with. Run:  $DEST/scripts/dominara wizard"; fi
fi
