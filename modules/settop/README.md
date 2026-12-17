# Use your server as a Kodi TV box

<p align="center">
  <img src="../../docs/images/kodi/10-library-on-home.png" alt="Kodi home screen with Jellyfin library posters" width="49%">
  <img src="../../docs/images/kodi/12-playing-sintel.png" alt="Kodi playing a film from Jellyfin" width="49%">
</p>

Choose **Be the box under my TV** during setup, or run `add settop` with the installed command from [brand.conf](../../brand.conf). Kodi runs as a separate user alongside [Jellyfin](../../docs/MEDIA_AUTOMATION_SETUP.md#1-check-playback-in-jellyfin). Plug in an HDMI display and follow the [first-run setup](../../docs/KODI_APPLIANCE.md#findings-worth-knowing) to enable the Jellyfin add-on and sync your library.

With no screen, Kodi waits. With a screen attached, you can watch local media while keeping the server online. Once the add-on and library are set up, you can also play from the Jellyfin library with Ethernet disconnected.

On a keyboard, **Ctrl+Alt+T** opens the text login prompt; **Ctrl+Alt+F7** returns to Kodi. Use `exec settop display` and `exec settop audio` to see what the server can detect. See the [appliance guide](../../docs/KODI_APPLIANCE.md) for manual installation, removal and troubleshooting.

The HP EliteDesk 800 G4 Mini played 1080p H.264 with VA-API decoding; Kodi used about 12% of one CPU core in the recorded playback check. See the [hardware evidence](../../docs/KODI_HARDWARE_CHECKS.md) for boot, audio and temperature measurements. 4K, HEVC and HDR on a TV, a physical USB remote, and HDMI-CEC remain unverified.
