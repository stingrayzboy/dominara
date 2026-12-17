# media: Jellyfin playback and shared libraries

## Scope

For a Jellyfin bug start with `quadlet/jellyfin.container`, `scripts/media.sh`
and `tests/media.test.sh`. The service is `jellyfin`. Kodi depends on this
module; optional managers and the request portal do not.

## Safety

- `~/homeserver/media` appears as `/media`. Check the matching library,
  then scan and play one synthetic or authorized item. `/health` alone
  cannot establish playback. Never trigger bulk scans as an install step.
- `10-local.conf` sets the advertised address. Preserve owner edits.
  Hardware belongs in the `20-gpu.conf` drop-in. Verify `/dev/dri`, the
  render group and actual device access; NVIDIA requires the driver and CDI.
  Never add a GPU automatically. See [acceleration](../../docs/HARDWARE_ACCELERATION.md).
- For transcodes check temperature under load, throttling and the relevant
  decoder. See [host limits](../../docs/contracts/host.md). For a TV-only
  bug go directly to the [TV box guide](../settop/AGENTS.md).

### Only when changing optional apps

Use the companion's own manifest and matching test. Jellyfin remains
independent. `--preview-media` keeps the six choices unchecked. Seerr's
stable ID is `jellyseerr`. UIs default to loopback; use bridge DNS for
peers. Require private authentication before wider exposure. qBittorrent
uses an ordinary connection, no VPN; never enable automatic forwarding.

`SHARED_PATHS` are borrowed, including empty folders. Keep staging out of
libraries. Managers get only their own writable library and explicitly
selected read-only input. Bazarr can change videos in selected directories.
Never recursively chown or privately relabel a shared library. Separate
binds can return `EXDEV`; test writes on synthetic fixtures, not `test -w`.
Prove the native import separately from a shell copy or FFmpeg decode.

## Verification

Run `bash tests/local-ci.sh media`. Verify playback and seek on a test
client. For shared paths run `bash tests/local-ci.sh media-network lifecycle`
plus the changed app. Confirm removal retains the libraries used by Samba.
Use the [storage and acceptance contract](../../docs/MEDIA_AUTOMATION_PROPOSAL.md)
for integration work and the [setup guide](../../docs/MEDIA_AUTOMATION_SETUP.md)
for owner steps. Do not enable general discovery until the gates pass.
