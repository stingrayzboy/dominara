# Organize movies with Radarr (Preview)

Run `dominara add radarr` and open its loopback UI using the tunnel from `dominara next`. Require login from all addresses before changing network exposure. Add `/media/movies` as the root folder and review naming and monitoring before importing.

For copy imports, opt in to the read-only movies staging input with `RADARR_IMPORT=yes` and match the `movies` category in your client. See the [movies and TV walkthrough](../../docs/MEDIA_AUTOMATION_SETUP.md#3-set-up-movies-or-tv) and [Radarr command reference](../../docs/MODULE_COMMANDS.md#radarr).
