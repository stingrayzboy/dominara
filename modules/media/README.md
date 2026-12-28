# Stream movies and music with Jellyfin

Choose **Stream my movies and music** in setup, or run `dominara add media`. Run `dominara next` for the browser address (normally port 8096), then create the administrator account. The Jellyfin app on a phone or TV uses the same address.

Put your files under `~/homeserver/media/`, then add matching libraries in Jellyfin. Movies, shows, music and home videos appear inside the app as `/media/movies`, `/media/tv`, `/media/music` and `/media/homevideos`. Scan and play one file before adding [optional media apps](../README.md#optional-media-apps-preview).

On supported Intel hosts, setup can offer to prepare HuC for low-power H.264 encoding; the option requires a manual reboot and is kept separate from Jellyfin's VAAPI setting. Verify playback after enabling the Jellyfin option because some driver combinations reject its VBR rate-control request. See [playback setup](../../docs/MEDIA_AUTOMATION_SETUP.md#1-check-playback-in-jellyfin), [Jellyfin commands](../../docs/MODULE_COMMANDS.md#media) and [hardware acceleration](../../docs/HARDWARE_ACCELERATION.md).
