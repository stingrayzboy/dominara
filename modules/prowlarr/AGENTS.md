# prowlarr: indexer connections

## Scope

`quadlet/prowlarr.container` mounts private configuration only. Managers
connect over `media-apps.network`. Neither a manager nor an indexer is
required to start the UI. Keep `scripts/prowlarr.sh` checks read-only.

## Safety

Do not supply default indexers or expose passkeys in URLs or diagnostics.
Require authentication on every address. Review sync settings before
saving an app connection: synchronization can change manager settings.

## Verification

Run `bash tests/local-ci.sh prowlarr media-network`. Verify readiness with
no indexers and no sync. Test selected managers separately using bridge
addresses `radarr:7878` and `sonarr:8989`, not host loopback.
