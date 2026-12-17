# jellyseerr: Seerr household requests

## Scope

Keep the `jellyseerr` ID in `quadlet/jellyseerr.container`, storage and
`scripts/jellyseerr.sh`. Setup needs a reachable Jellyfin address, not
container localhost. The portal needs no filesystem access to libraries.

## Safety

Separate requester and approver roles. Keep automatic approval off.
Configure a profile and root for each enabled manager. A readiness check
must never submit or approve a request.

## Verification

Run `bash tests/local-ci.sh jellyseerr media-network`. With test accounts
and isolated managers, verify pending and rejected requests send nothing.
Approve one movie and one series separately and check their destinations.
