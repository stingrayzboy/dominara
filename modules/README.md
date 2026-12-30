# Choose a module

Each module directory has an owner guide (`README.md`), maintenance instructions (`AGENTS.md`), a `module.conf` manifest and a `next-steps.txt` checklist. Guided setup uses these descriptions; run `dominara add`, `dominara remove` or `dominara next` after setup.

| I want to… | Read next |
| --- | --- |
| Stream media or use the server as a TV box | [Jellyfin](media/README.md), [Kodi](settop/README.md) |
| Upload photos, sync files or share folders | [Immich](photos/README.md), [Nextcloud](files/README.md), [Samba](nas/README.md) |
| Find apps, administer the server or view its health | [Homepage](homepage/README.md), [Cockpit](console/README.md), [Monitoring](monitoring/README.md) |
| Connect from outside home or back up to USB | [Tailscale](remote/README.md), [Backups](backup/README.md) |
| Run or chat with AI models | [Ollama](ai-server/README.md), [Open WebUI](ai-client/README.md) |
| Connect an AI assistant over MCP | [AI assistant tools (MCP)](mcp/README.md) |

## Optional media apps (Preview)

These modules start unchecked. The [shared walkthrough](../docs/MEDIA_AUTOMATION_SETUP.md) explains which apps to combine and what has been verified.

| Role | Module guide |
| --- | --- |
| Receive downloads | [qBittorrent](qbittorrent/README.md) |
| Organize movies or TV | [Radarr](radarr/README.md), [Sonarr](sonarr/README.md) |
| Connect indexers | [Prowlarr](prowlarr/README.md) |
| Add subtitles | [Bazarr](bazarr/README.md) |
| Request movies or shows | [Seerr (`jellyseerr`)](jellyseerr/README.md) |
