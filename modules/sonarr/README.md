# Organize TV series with Sonarr (Preview)

Run `dominara add sonarr` and open its loopback UI using the tunnel from `dominara next`. Require login from all addresses before changing network exposure. Set `/media/tv` as the root folder and check season monitoring before importing.

For copy imports, opt in to the read-only TV staging input with `SONARR_IMPORT=yes` and match the `tv` category in your client. Verify one episode lands in the expected series and season. See the [movies and TV walkthrough](../../docs/MEDIA_AUTOMATION_SETUP.md#3-set-up-movies-or-tv) and [Sonarr command reference](../../docs/MODULE_COMMANDS.md#sonarr).
