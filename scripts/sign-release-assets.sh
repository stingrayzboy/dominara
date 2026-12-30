#!/usr/bin/env bash
# Create an archive, signed checksum manifest, and detached signatures for a release.
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
if [ "$#" -ne 2 ]; then
  echo 'Usage: scripts/sign-release-assets.sh ARCHIVE OUTPUT_DIRECTORY' >&2
  exit 2
fi
archive="$1"
out="$2"
[ -f "$archive" ] || { echo 'sign-release-assets: archive is missing.' >&2; exit 1; }
[ -n "${RELEASE_SIGNING_PRIVATE_KEY:-}" ] || { echo 'sign-release-assets: RELEASE_SIGNING_PRIVATE_KEY is unavailable.' >&2; exit 1; }
command -v openssl >/dev/null 2>&1 || { echo 'sign-release-assets: openssl is required.' >&2; exit 1; }
command -v sha256sum >/dev/null 2>&1 || { echo 'sign-release-assets: sha256sum is required.' >&2; exit 1; }

key_id="$(cat "$here/config/release-signing-current")"
case "$key_id" in release-ed25519-[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) ;; *) echo 'sign-release-assets: invalid configured signing key ID.' >&2; exit 1 ;; esac
public_key="$here/config/$key_id.pub"
[ -f "$public_key" ] || { echo "sign-release-assets: public key $key_id is missing." >&2; exit 1; }
mkdir -p "$out"
work="$(mktemp -d "${TMPDIR:-/tmp}/dominara-release-sign.XXXXXX")"
trap 'rm -rf -- "$work"' EXIT HUP INT TERM
umask 077
printf '%s' "$RELEASE_SIGNING_PRIVATE_KEY" > "$work/private.pem"
openssl pkey -in "$work/private.pem" -pubout -out "$work/derived.pub" >/dev/null 2>&1 || {
  echo 'sign-release-assets: signing key is not a readable private key.' >&2; exit 1;
}
cmp -s "$public_key" "$work/derived.pub" || {
  echo "sign-release-assets: private key does not match trusted public key $key_id." >&2; exit 1;
}

file="$(basename "$archive")"
case "$file" in homeserver-[0-9]*.tar.gz) ;; *) echo 'sign-release-assets: archive filename is invalid.' >&2; exit 1 ;; esac
case "$(uname -s)" in
  Darwin) expires="$(date -u -v+180d '+%Y-%m-%dT%H:%M:%SZ')" ;;
  *) expires="$(date -u -d '+180 days' '+%Y-%m-%dT%H:%M:%SZ')" ;;
esac
manifest="$out/SHA256SUMS"
printf '# Key-ID: %s\n# Expires: %s\n' "$key_id" "$expires" > "$manifest"
(cd "$(dirname "$archive")" && sha256sum "$file") >> "$manifest"
openssl pkeyutl -sign -rawin -inkey "$work/private.pem" -in "$manifest" -out "$out/SHA256SUMS.sig" >/dev/null 2>&1 || {
  echo 'sign-release-assets: could not sign SHA256SUMS.' >&2; exit 1;
}
openssl pkeyutl -sign -rawin -inkey "$work/private.pem" -in "$archive" -out "$out/$file.sig" >/dev/null 2>&1 || {
  echo 'sign-release-assets: could not sign release archive.' >&2; exit 1;
}
chmod 0644 "$manifest" "$out/SHA256SUMS.sig" "$out/$file.sig"
echo "Signed $file and SHA256SUMS with $key_id (valid until $expires)."
