# Release signing and installer verification

The one-line installer treats the release signing key embedded in `install.sh` as its trust root. It downloads the release archive, the signed `SHA256SUMS` manifest, and both detached Ed25519 signatures. It verifies the manifest signature, checks the signed key ID and expiry, verifies the archive signature, checks the archive digest against the signed manifest, and only then extracts files. A user-supplied `--sha256` is an extra check; it cannot override signature failures.

The installer does not trust a public key or verifier downloaded beside the archive. A missing signature, unknown key ID, invalid signature, malformed or expired metadata, missing checksum entry, checksum mismatch, or missing verifier stops before extraction. GitHub's automatically generated tag archive is not a fallback because it has no Dominara signature.

## Configure release signing

The workflow uses an Ed25519 private key stored only as the Actions environment secret `RELEASE_SIGNING_PRIVATE_KEY`. The matching public key and key ID are checked into `config/`; the public key is also pinned in `install.sh` so it can be verified before the release archive is unpacked.

1. In the repository's **Settings → Environments**, create an environment named `release-signing`.
2. Add the multiline private PEM as the `RELEASE_SIGNING_PRIVATE_KEY` environment secret. Do not commit or paste the private key into an issue, workflow file, or log.
3. Configure the environment to require maintainer approval before a job can use the secret.
4. Publish a GitHub Release, or run **Actions → Sign release artifacts → Run workflow** for an already-published tag. The workflow checks out trusted tooling from `main`, archives the selected tag without running its code, signs the archive and manifest, then attaches the archive, `SHA256SUMS`, and their `.sig` files to that release.

For a release tag `v3.4.0`, the expected assets are `homeserver-3.4.0.tar.gz`, `homeserver-3.4.0.tar.gz.sig`, `SHA256SUMS`, and `SHA256SUMS.sig`. The signed manifest records the signing key ID, a 180-day validity window, and the archive SHA-256. Publishing a release does not make it installable until the workflow has uploaded all assets; during that interval the installer fails closed.

## Verify locally

A maintainer with OpenSSL can verify the release assets before publication or during an investigation:

```bash
openssl pkeyutl -verify -rawin -pubin \
  -inkey config/release-ed25519-2026-12-29.pub \
  -in SHA256SUMS -sigfile SHA256SUMS.sig
openssl pkeyutl -verify -rawin -pubin \
  -inkey config/release-ed25519-2026-12-29.pub \
  -in homeserver-3.4.0.tar.gz \
  -sigfile homeserver-3.4.0.tar.gz.sig
sha256sum --check SHA256SUMS
```

Check that the signed `# Key-ID:` is `release-ed25519-2026-12-29` and `# Expires:` is still in the future. The manifest signature covers both metadata lines and the checksum.

## Rotate or revoke the key

The installed keyring is never updated from release assets. To rotate, first add the new public key and key ID to `config/` and add it to the pinned key map in `install.sh`, while keeping the old key trusted. Publish that installer update under the old signing key so existing installations can adopt the expanded trust set. Then update `config/release-signing-current` and the environment secret to the new key, and publish a release signed by the new key. Keep the old key trusted until users have had a release window to update; only then remove it from the installer key map and retire the old secret. Never silently trust a key supplied by the release being verified.

If a private key is suspected compromised, stop the signing workflow and revoke its environment secret. Remove the key from the trusted key map in a reviewed installer update, and publish using a separately provisioned key. Existing installations with only the revoked key will refuse later signatures; they must obtain the updated installer through the project's trusted HTTPS source or a separately verified recovery path. Do not work around the refusal by copying an unverified key from a release.

An expired manifest is not refreshed by the installer. The maintainer must publish a new release or rerun the signing workflow for a reviewed, already-published release. An invalid signature or checksum mismatch requires investigating the release assets; never treat a checksum from the same unsigned release page as a recovery trust root.

## Current trust identity

| Key ID | Algorithm | SHA-256 fingerprint of DER public key |
| --- | --- | --- |
| `release-ed25519-2026-12-29` | Ed25519 | `e427a9725f3d5ce25e51ecba85eecc7da0ad9dff64ae2f720ef27008e1f93c50` |

The fingerprint can be recomputed with:

```bash
openssl pkey -pubin -in config/release-ed25519-2026-12-29.pub -outform DER | sha256sum
```
