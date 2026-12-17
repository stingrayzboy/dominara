# Add subtitles with Bazarr (Preview)

Run `dominara add bazarr`, choose an administrator password and use the loopback tunnel from `dominara next`. Connect Radarr or Sonarr and test that connection. By default Bazarr has no library mounts. Set `BAZARR_LIBRARIES` to `movies`, `tv` or `both` to grant access, then run `dominara apply` and restart Bazarr. This access also permits changes to video files in the chosen libraries.

Choose providers and a language profile, then try one missing subtitle and verify playback in Jellyfin. See the [subtitle walkthrough](../../docs/MEDIA_AUTOMATION_SETUP.md#7-set-up-bazarr-for-subtitles).
