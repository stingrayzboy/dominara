# qbittorrent: transfer staging

## Scope

`quadlet/qbittorrent.container` mounts private configuration and borrowed
`/downloads/incomplete` and `/downloads/complete` trees. Keep `movies` and
`tv` categories under complete. The client needs no library mounts.

## Safety

This uses the ordinary network connection, without a VPN. Keep peer ports
unpublished and automatic forwarding off. Review `lib/media-setup.py` for
initial credentials; keep passwords, cookies and transfer links private.

## Verification

Run `bash tests/local-ci.sh qbittorrent media-network lifecycle`. Use
`scripts/qbittorrent.sh check --login` to test authentication and forwarding
without a transfer. Confirm removal retains both staging trees.
