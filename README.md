<p align="center">
  <img src="docs/banner.svg" alt="Dominara. Your domain. Your rules. Self-hosted, self-governed, self-reliant." width="100%">
</p>

**Dominara turns a spare computer into a private home server** for your movies, photos, files, backups and more. A guided setup runs on Ubuntu with rootless Podman and systemd. Choose the features you want, review the plan, and confirm before setup changes the server. You can add or remove features later; removal keeps your data by default.

## 🚀 Install

On a fresh **Ubuntu Server 26.04 LTS** machine (x86, 8 GB RAM or more, SSD and wired Ethernet), run as your normal user:

```bash
wget -O- https://raw.githubusercontent.com/stingrayzboy/dominara/main/install.sh | bash
```

This verifies the latest release’s pinned signatures and signed checksums before installing the `dominara` command, then opens guided setup. The wizard asks before installing modules. See the [installation guide](docs/INSTALL.md) to prepare Ubuntu, inspect the installer first, pin a release or install from a checkout.

Want to connect an AI assistant? Add MCP with `dominara add mcp`; remove it with `dominara remove mcp` whenever you like. See the [MCP guide](docs/MCP_OBSERVE.md) for its capabilities, limits and integration steps.

<p align="center"><img src="docs/images/wizard-screen.png" alt="Guided setup showing hardware checks and a list of modules to select" width="100%"></p>

### Not sure what your server's current IP address is?

Run this on your **personal Mac or Windows PC**, with Python 3.10 or newer. No repository clone is needed.

**Mac (Terminal)**

```bash
wget -qO- https://raw.githubusercontent.com/stingrayzboy/dominara/main/scripts/network-discovery.py | python3 -
```

**Windows (PowerShell)**

```powershell
(Invoke-WebRequest -UseBasicParsing 'https://raw.githubusercontent.com/stingrayzboy/dominara/main/scripts/network-discovery.py').Content | py -3 -
```

The tool lists addresses your computer has already seen. Choose **C** and select which devices to check for SSH. See [Find your server](docs/NETWORK_DISCOVERY.md) for the macOS `curl` alternative and what to do if your server doesn't appear.

## What can it run?

Each row is a module you can choose in setup or add later.

| I want to… | Module | Start here |
| --- | --- | --- |
| Stream my movies, TV and music | `media` | [Jellyfin](modules/media/README.md) |
| Upload and browse my phone photos | `photos` | [Immich](modules/photos/README.md) |
| Sync my files, calendar and contacts | `files` | [Nextcloud](modules/files/README.md) |
| Open shared folders on a Mac or PC | `nas` | [Samba](modules/nas/README.md) |
| Plug the server into my TV | `settop` | [Kodi TV box and travel mode](modules/settop/README.md) |
| Find all my web apps from one bookmark | `homepage` | [Service homepage](modules/homepage/README.md) |
| Manage the server in a browser | `console` | [Cockpit](modules/console/README.md) |
| See charts for disk, heat and service health | `monitoring` | [Grafana and Prometheus](modules/monitoring/README.md) |
| Connect while away from home | `remote` | [Tailscale](modules/remote/README.md) |
| Back up to an encrypted USB drive | `backup` | [Backups and restore tests](modules/backup/README.md) |
| Run AI models locally | `ai-server` | [Ollama](modules/ai-server/README.md) |
| Chat with models in a browser | `ai-client` | [Open WebUI](modules/ai-client/README.md) |
| Connect an AI assistant to server status and safe plans | `mcp` | [MCP tools](modules/mcp/README.md) |

**[Optional media apps (Preview)](modules/README.md#optional-media-apps-preview):** qBittorrent, Radarr, Sonarr, Prowlarr, Bazarr and Seerr start unchecked. Each has its own guide; the [shared walkthrough](docs/MEDIA_AUTOMATION_SETUP.md) shows how to connect them.

## Find the right guide

| I need to… | Read next |
| --- | --- |
| Prepare a machine or choose an install method | [Installation](docs/INSTALL.md) |
| Understand security boundaries, threats and current gaps | [Home-server threat model](docs/THREAT_MODEL.md) |
| See every listener and its intended audience | [Network exposure inventory](docs/NETWORK_EXPOSURE.md) |
| Find app addresses, finish setup, add or remove a module, or fix a stopped service | [Manage your server](docs/MANAGE.md) |
| Rotate an Immich or Nextcloud database password | [Database access and recovery](docs/MANAGE.md#database-access) |
| Look up my server's IP from a Mac or Windows PC | [Find your server](docs/NETWORK_DISCOVERY.md) |
| Run a check or manage a specific app | [Module commands](docs/MODULE_COMMANDS.md) |
| Change a port, network access, memory limit or backup schedule | [Settings](config/README.md) |
| Deploy an update, roll back or rebuild after a failure | [Runbook](docs/RUNBOOK.md) |
| Check whether my hardware has been tried | [Hardware profiles and compatibility](docs/HARDWARE_PROFILES.md) |
| Set up hardware video transcoding | [Hardware acceleration](docs/HARDWARE_ACCELERATION.md) |
| Find the code, run tests or submit a change | [Contributing](CONTRIBUTING.md) |
| Evaluate MCP agent behavior with safe synthetic scenarios | [MCP agent-readiness benchmark](docs/MCP_READINESS_BENCHMARK.md) and its [baseline](docs/MCP_READINESS_BASELINE.md) |
| Work on the project with a coding agent | [Agent instructions](AGENTS.md) |
## Rotate an Immich or Nextcloud database password

Run these on the server. Preview first, then replace `immich` with `nextcloud` if that is the app you are repairing:

```bash
dominara db immich reset-password --dry-run
dominara db immich reset-password
```

Dominara updates and verifies the database credentials and every app copy, then restarts the app. It never prints the generated password. If a reset reports a recovery state, resolve the reported issue and rerun the same command; Dominara resumes any staged rotation safely. See [database access and recovery](docs/MANAGE.md#database-access) for the full procedure.

## Explore the repository

Each top-level directory and module has a guide for people and an `AGENTS.md` for local maintenance instructions. The `.github` guide is named `WORKFLOWS.md` so GitHub displays this README on the repository homepage.

| Area | Directory guides |
| --- | --- |
| Service definitions and module catalog | [modules](modules/README.md), [quadlet](quadlet/README.md), [services](services/README.md), [optional](optional/README.md) |
| Server commands and shared implementation | [scripts](scripts/README.md), [lib](lib/README.md) |
| Host configuration, credentials and user units | [host](host/README.md), [config](config/README.md), [env](env/README.md), [systemd-user](systemd-user/README.md) |
| Server health and recovery | [monitoring](monitoring/README.md), [backup](backup/README.md) |
| Documentation and contributor workflows | [docs](docs/README.md), [skills](skills/README.md), [tests](tests/README.md), [GitHub Actions](.github/WORKFLOWS.md), [Git hooks](.githooks/README.md) |

## ⚠️ Honest limits

- An encrypted USB drive in the same room is one local backup, not offsite protection. The first backup overheated the maintainer's mini PC. See [how to check a backup](modules/backup/README.md).
- The [hardware guide](docs/HARDWARE_PROFILES.md#hardware-compatibility) records what ran on physical machines and VMs. AMD graphics, Intel Arc and ARM are unverified, as is live hardware transcoding to a real phone or TV app.
- [Remote sign-in](modules/remote/README.md) was tested with a real account; sign-out and device removal from the admin page were not.
- [Kodi](modules/settop/README.md) played 1080p H.264 on the mini PC; 4K, HEVC, HDR, a physical USB remote and HDMI-CEC remain unverified there.
- [Local AI inference](modules/ai-server/README.md) was measured at a 32k context with one request slot. A full OpenCode tool round trip and Open WebUI conversation have not been validated on this release. The model API has no login.

## 🤝 Help make it better

Try it on different hardware, report a bug or improve the docs. [Contributing](CONTRIBUTING.md) explains where to start and how to test on a disposable machine. If it helps you, [star the repo](https://github.com/stingrayzboy/dominara) so others can find it.

## 📄 Licence

Free and open source under the [Apache License 2.0](LICENSE), with no warranty. See [NOTICE](NOTICE) for attribution. Each installed application has its own licence.
