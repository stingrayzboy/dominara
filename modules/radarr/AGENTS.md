# radarr: movie library management

## Scope

`quadlet/radarr.container` grants write access to `/media/movies`.
`RADARR_IMPORT=yes` in the settings makes `lib/render.sh` add only
`/downloads/complete/movies` as read-only input. The client is optional.

## Safety

Keep the library and staging files separate from private configuration.
Never mount TV or incomplete downloads. Review naming and monitoring
before importing. Separate mounts can prevent hard links; use copy imports.

## Verification

Run `bash tests/local-ci.sh radarr render lifecycle`. `scripts/radarr.sh`
checks readiness only. Import one synthetic movie through Radarr, compare
source and destination bytes and verify playback with the source intact.
