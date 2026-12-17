# nas: Samba shares

## Scope

`scripts/setup-nas.sh` renders `host/smb.conf.example`. `scripts/nas.sh`
inspects shares and sessions. Media folders may also serve Jellyfin;
creating shares gives Samba no deletion rights over their contents.

## Safety

Preserve existing shares and the original `smb.conf.before-homeserver`.
Check connections before restarting. Samba passwords are separate from
login passwords; use the interactive prompt. Never export download staging.

## Verification

Run `bash tests/local-ci.sh nas system lifecycle`. Check `testparm` and
`smbd`, then read and write a synthetic file from an authenticated client.
Remove each module first in separate fixtures and check the shared files.
