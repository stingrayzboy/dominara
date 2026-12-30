# Working on the home server

This repo manages Ubuntu Server with Bash, rootless Podman, Quadlet and
systemd. It contains configuration, never the owner's data. Start with
`hostname` and `git status -sb`. Respect existing work. Read the matching
link below, including when a change lives outside its module directory.
Follow links only when the task crosses that boundary.

## Universal constraints

0. Only do what the owner selected. Show the plan before confirmation.
   Convenience features are opt-in. A preview must leave state unchanged.
1. Read first. Get explicit approval for the target and action before
   changing a machine. Never treat a real server as a test fixture.
2. Distinguish the development machine, disposable VM and production.
   Stay on the owner's network. No router changes or unsolicited probes.
3. Keep data by default. Deletion requires the module name and verified
   ownership. Never follow links, cross mounts or delete borrowed paths.
   Ask before irreversible operations, downtime, reboots or access changes.
4. Never expose secrets in output, logs, arguments, commits or chat.
   Use private files (0600) or stdin. Track only example environments.
   Redact before display. Check the index and history before pushing.
5. Verify outcomes and failure paths. Report the environment, evidence
   and untested cases; a running process does not prove a working feature.
6. Run `scripts/preflight.sh` before installation. Stop on missing mounts,
   unusable disk space or failed checks. Never bypass a gate silently.
7. Keep hooks enabled. Use an imperative commit subject, a body explaining
   why, and the human as sole author. Never commit unrelated changes.
8. Read names from `brand.conf` (`HS_BRAND_NAME`, `HS_BRAND_COMMAND`).
   Keep developer-side scripts compatible with macOS Bash 3.2.

## Find the smallest relevant context

| Task or path | Read next |
| --- | --- |
| Jellyfin, `quadlet/jellyfin.container`, shared media paths | [Media](modules/media/AGENTS.md) |
| Kodi, HDMI, ALSA or `host/kodi/` | [TV box](modules/settop/AGENTS.md) |
| Downloads and library managers | [qBittorrent](modules/qbittorrent/AGENTS.md), [Radarr](modules/radarr/AGENTS.md), [Sonarr](modules/sonarr/AGENTS.md) |
| Indexers, subtitles or household requests | [Prowlarr](modules/prowlarr/AGENTS.md), [Bazarr](modules/bazarr/AGENTS.md), [Seerr](modules/jellyseerr/AGENTS.md) |
| Model catalog, inference GPU, Ollama, MCP or `services/ai-config` | [AI server](modules/ai-server/AGENTS.md), [MCP](modules/mcp/AGENTS.md) |
| Open WebUI, chat storage or backend selection | [AI client](modules/ai-client/AGENTS.md) |
| Immich, Nextcloud or Samba | [Photos](modules/photos/AGENTS.md), [Files](modules/files/AGENTS.md), [Network shares](modules/nas/AGENTS.md) |
| Cockpit, Tailscale or `services/homepage/` | [Console](modules/console/AGENTS.md), [Remote access](modules/remote/AGENTS.md), [Homepage](modules/homepage/AGENTS.md) |
| `backup/`, restore, snapshots, backup timers or USB setup | [Backup](modules/backup/AGENTS.md) |
| `monitoring/`, exporters, provisioning or dashboards | [Monitoring](modules/monitoring/AGENTS.md) |
| Add a module, edit a manifest, setting, wizard or Quadlet | [Module development](skills/module-development/SKILL.md) |
| Review a diff or PR, audit a subsystem, or assess technical debt | [Change review](skills/change-review/SKILL.md) |
| MCP diagnostics, authorization, audit, or agent-readiness benchmark | [MCP OBSERVE](docs/MCP_OBSERVE.md), [diagnostic contract](docs/DIAGNOSTIC_RESPONSES.md), [benchmark and baseline](docs/MCP_READINESS_BENCHMARK.md) |
| Installation, removal, receipts, secrets, remote access or permissions | [Safety review](skills/safety-review/SKILL.md) |
| Images, deployment, verification, rollback or packaging | [Release validation](skills/release-validation/SKILL.md) |
| Open or update a pull request, capture screenshots or show validation | [PR evidence](skills/pr-evidence/SKILL.md) |
| Drive layout, hardware detection, heat or machine-specific operations | [Host operations](docs/contracts/host.md) |
| Why context is split and where new lessons belong | [Decision record](docs/decisions/0001-progressive-context.md) |

For work organized by path, use the applicable directory instructions:

| Area | Directory instructions |
| --- | --- |
| Modules, containers and helper services | [modules](modules/AGENTS.md), [quadlet](quadlet/AGENTS.md), [services](services/AGENTS.md), [optional](optional/AGENTS.md) |
| Commands and shared code | [scripts](scripts/AGENTS.md), [lib](lib/AGENTS.md) |
| Host, settings, secrets and user units | [host](host/AGENTS.md), [config](config/AGENTS.md), [env](env/AGENTS.md), [systemd-user](systemd-user/AGENTS.md) |
| Health and recovery | [monitoring](monitoring/AGENTS.md), [backup](backup/AGENTS.md) |
| Documentation and contributor workflows | [docs](docs/AGENTS.md), [skills](skills/AGENTS.md), [tests](tests/AGENTS.md), [GitHub Actions](.github/AGENTS.md), [Git hooks](.githooks/AGENTS.md) |

For a module, read its `modules/<id>/AGENTS.md` and `module.conf`. Paths and
commands in guides start at the repo root unless marked otherwise. Read
`next-steps.txt` for owner tasks. The [contributor guide](CONTRIBUTING.md) covers
human workflow. The [README](README.md) routes owners to the setup and
service guides.

## Verification

Use a disposable Linux VM, or `bash tests/local-ci.sh <area>` for targeted
Ubuntu 26.04 Podman CI and `bash tests/local-ci.sh` for the full suite.
Stage intended new files first. Never run the suite directly on macOS or
production. `bash -n` is safe anywhere. Installed lifecycle checks need a
booted disposable Ubuntu Server VM. See [test setup](tests/README.md).
The MCP agent-readiness benchmark is deterministic and offline; its fixtures
are synthetic, and a passing harness test is not a score for a real agent.
See [benchmark limits and release thresholds](docs/MCP_READINESS_BENCHMARK.md).
