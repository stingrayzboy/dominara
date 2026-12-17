# settop: Kodi TV appliance

## Scope

`scripts/setup-kodi.sh` installs `host/kodi/` for the dedicated `kodi`
account. `kodi-appliance.service` runs on the host. It depends on
[Jellyfin](../media/AGENTS.md) for playback but does not own the server.

## Safety

Keep `--vm` display emulation off real hardware. Preserve `--no-autostart`
and the debug console escape path. Installer `--undo` keeps the account
and its settings. Do not reset Jellyfin to fix a local display problem.

## Verification

Run `bash tests/local-ci.sh settop setup-kodi kodi-host`. Check display,
audio and Jellyfin connectivity with `scripts/settop.sh`. Verify remote
navigation, picture and sound on physical hardware using the
[appliance guide](../../docs/KODI_APPLIANCE.md).
