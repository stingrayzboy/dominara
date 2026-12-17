# photos: Immich uploads and search

## Scope

`quadlet/immich-server.container` mounts `~/homeserver/data/photos` at
`/data`. `scripts/photos.sh` inspects the server and queues. Machine
learning is optional; uploads must work when it is disabled.

## Safety

Protect originals and the database under `~/homeserver/appdata/immich`
as a recovery pair. External libraries are borrowed. Keep account details,
location data and private images out of diagnostics and test fixtures.

## Verification

Run `bash tests/local-ci.sh photos bootstrap restore`. Upload a synthetic
photo and retrieve the original. Check processing jobs separately from
the server ping; test search only when its worker is enabled.
