# bazarr: subtitle management

## Scope

`quadlet/bazarr.container` mounts private settings only. `lib/render.sh`
adds the libraries selected by `BAZARR_LIBRARIES` (default `none`).
Match paths with Radarr (`/media/movies`) or Sonarr (`/media/tv`).

## Safety

Writable directory access allows changes to videos as well as subtitles.
Treat both as borrowed. Keep bulk searches and replacement off. The
readiness check in `scripts/bazarr.sh` must never contact providers.

## Verification

Run `bash tests/local-ci.sh bazarr render lifecycle`. Check that unselected
libraries are absent. Add one synthetic subtitle, verify playback and
confirm removal leaves both the video and subtitle intact.
