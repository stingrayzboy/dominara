# Manage your server

Run these commands on the server.

## Find your apps and finish setup

Start with `dominara status` for installed modules and addresses, or `dominara next` for the **Your turn** checklist. The checklist is also saved as `~/SERVER-NEXT-STEPS.txt`; if `qrencode` is installed, phone-friendly steps can include a QR code. Use the addresses shown there if you've changed ports or network settings.

If you don't have the server's address yet, [look it up from your Mac or Windows PC](NETWORK_DISCOVERY.md).

<details>
<summary>See an example of the server menu</summary>

![The server menu shows running modules, uninstalled Preview modules and add, remove and repair commands](images/server-status.webp)

*“Your server today” on an existing installation. Local addresses are redacted.*

</details>

| App | Default address | First step |
| --- | --- | --- |
| Jellyfin | `http://<server-ip>:8096` | Finish its browser wizard and add libraries under `/media`. |
| Immich | `http://<server-ip>:2283` | Create the administrator, then enable backup in the Immich phone app. |
| Nextcloud | `http://<server-ip>:8081` | Sign in as `admin` with the password you chose or saved during setup. |
| Grafana | `http://<server-ip>:3000` | Sign in as `admin` with the Grafana password from setup. Performance and Logs dashboards are provisioned for you. |
| Cockpit | `https://<server-ip>:9091` | Sign in with your server account. |
| Samba | `smb://<server-ip>` (Mac), `\\<server-ip>` (Windows) | Use the separate Samba password. On Mac, open **Finder → Go → Connect to Server**. |

For a single bookmark to the apps reachable at your server address, add the [service homepage](../modules/homepage/README.md).

## Server commands

| Command | What it does |
| --- | --- |
| `dominara` | Guided setup on a new server, or the server menu on an existing one. |
| `dominara status` / `dominara next` | Show installed services and their URLs, or list remaining setup steps. |
| `dominara add [MODULE]` / `dominara remove [MODULE]` | Choose a module by name or use the interactive list. |
| `dominara repair` | Start installed modules that aren't running. |
| `dominara hardware` | Review optional hardware setup, such as NVIDIA acceleration for Jellyfin or SMART disk health. |
| `dominara probe [--ai]` | Report machine details and, with `--ai`, suitability for local models. |
| `dominara apply` | Apply [settings](../config/README.md). See `--no-start`, `--no-secrets` and `--address IP`. |
| `dominara exec MODULE VERB` | Run an app-specific command; see the [module manual](MODULE_COMMANDS.md). |
| `dominara update [--dry-run]` | Refresh Dominara and APT indexes, then report available package and app image changes. |
| `dominara upgrade [--dry-run] [--yes]` | Apply APT package updates and eligible app container image updates. |
| `dominara db APP VERB` | Manage the Immich or Nextcloud database; see [Database access](#database-access). |
| `dominara module --help` / `dominara help` | Get lifecycle options or list top-level commands. |
| `dominara module graph [ID...]` | Read module dependencies, reverse dependencies and shared resources. Add `--plain` for tab-separated output. |

Wizard screens support `--plain` for plain text. For changes that offer `--dry-run`, use it to preview the plan. `--yes`, where supported, skips the ordinary confirmation.

### Understand module relationships

`dominara module graph` reads the same module manifests as install and removal.
It lists direct and transitive dependencies, direct and transitive reverse
dependencies, each module's declared data/configuration/borrowed paths, and
overlapping paths between modules. A module-specific view is available with
`dominara module graph media`. Use `--plain` for deterministic tab-separated
records that can be filtered with tools such as `awk`. The command validates
all dependency and shared-with references and reports missing modules or
dependency cycles. It only reads manifests; it does not inspect or change
installed services, files, or module selections.

### Update metadata and upgrade app images

If your installed Dominara release predates `dominara update`, run the installer once to get the commands:

```bash
wget -O- https://raw.githubusercontent.com/stingrayzboy/dominara/main/install.sh | bash -s -- --no-wizard
```

`dominara update` refreshes the installed Dominara release and APT package indexes, then previews package and container image changes. It does not install packages or restart apps. If updates are available, it tells you to run `dominara upgrade`. For containers, Dominara uses only image pins in its installed release; it does not look up a newer tag in the image registry. `dominara upgrade` simulates available APT upgrades and asks before applying package changes and eligible forward patch image updates. Other major/minor image changes, database image migrations, stopped apps and edited units stay on the manual review path. For Immich v3 to v4, `update` prints the phone client prerequisite and links [the migration guide](IMMICH_V4_MIGRATION.md); `upgrade` asks for confirmation, creates and verifies a private database dump, then applies the release-pinned server and machine-learning images together. Photo originals are left untouched. If Immich v4 is already installed while the managed release still pins v3, `upgrade` explains the mismatch and leaves Immich unchanged. Over SSH, `upgrade` can still apply confirmed app image updates; it defers host package updates to a local console so a system package restart cannot interrupt remote access.

The default asks before installing packages, pulling images or restarting services. `dominara update --dry-run` changes nothing; `dominara upgrade --dry-run` previews package and app changes without modifying packages, units, images or services. Read release notes and make sure data has a restorable backup before applying an update. Updated unit files are saved under `~/.config/containers/systemd.bak-upgrade-*`.

<details>
<summary>See the command-line help screen</summary>

![Terminal help listing status, next, add, remove, repair and other commands](images/cli-help.webp)

*Output of `help`, with shell prompts redacted.*

</details>

### Preview removal

`dominara remove MODULE --dry-run` shows which containers, files and packages would be removed. The default keeps your data; deletion requires typing the module name and can offer a copy first. Removal respects dependencies and keeps shared resources, borrowed paths, links and mounted drives safe. It removes only packages the project recorded as installed; older setups without receipts require `--remove-packages` to opt in. The backup drive, repository and encryption password file are kept. If interrupted, rerun the removal to finish.

### Inspect an app before changing it

Run `dominara exec` for the supported modules. `dominara exec MODULE --help` and `dominara exec MODULE VERB --help` work before the app is installed. For example, inspect Immich before requesting a scan:

```text
dominara exec photos check
dominara exec photos libraries
dominara exec photos scan LIBRARY_UUID --dry-run
```

Replace `LIBRARY_UUID` with the ID from `libraries`. Remove `--dry-run` and confirm to queue one external-library scan. The [Immich manual](MODULE_COMMANDS.md#photos) covers API key setup.

For contributors, [MCP OBSERVE and PLAN](MCP_OBSERVE.md) documents the optional adapter's read-only checks and non-mutating service restart plans; [MCP next steps](MCP_NEXT_STEPS.md) describes later milestones.

### Database access

For `APP`, use `immich` or `nextcloud`. `dominara db APP shell` opens a database prompt, `dominara db APP dump` writes a private copy, and `dominara db APP reset-password` updates every consumer and verifies the new password. Database credentials are generated and kept in mode-600 files. Use the command to reset them rather than editing files by hand.

Preview the plan, then run the command for the app whose credentials need rotation:

```bash
dominara db immich reset-password --dry-run
dominara db immich reset-password
```

For Nextcloud, use `dominara db nextcloud reset-password`. Confirm the plan when prompted. Dominara generates the credential and updates the database, both env files, and, for Nextcloud, `config.php`; it checks the database logins and restarts the app. The password is not printed. Expect a short app interruption during restart.

If a reset reports that it kept a recovery state, rerun the same command after resolving the reported service or permission problem. Dominara keeps a private staged credential and a recovery marker under `~/homeserver/appdata/APP`; the marker contains only a pending state, never the credential. A retry checks the database first and reuses the staged credential when one exists. If interruption happened before staging, the database was not changed and a fresh rotation starts safely. Do not edit or remove the staged files or marker by hand. For Nextcloud, keep its container running while the reset updates `config.php`.

### Operation history

`dominara history` lists the latest 50 events. Filter by operation, module or service target, outcome, or UTC date; for example:

```bash
dominara history --limit 20
dominara history --operation backup --outcome failed
dominara history --target photos --since 2026-01-01
```

The log is local to the account that runs Dominara, at `~/.local/state/dominara/event-history.jsonl` (or `$XDG_STATE_HOME/dominara/event-history.jsonl` when set). Dominara restricts the directory to mode `700` and files to `600`. It keeps the current segment plus five rotated segments, each capped at 1 MiB. Events contain only a UTC timestamp, fixed operation name, module or service IDs, outcome, and random run ID. They never contain command arguments, environment values, service output, or secrets. A `started` record without a final outcome means the operation was interrupted or the process stopped before it could report completion. This history is operational context; it is not a backup, restore receipt, or proof that data is recoverable.

Available filters are `--limit N` (1–1000), `--operation NAME`, `--target ID`, `--outcome started|succeeded|failed|interrupted`, and `--since YYYY-MM-DD`.

## When something stops working

| Symptom | Start with |
| --- | --- |
| A container is unhealthy or keeps restarting | `journalctl --user -u UNIT -n 100`, then `podman logs CONTAINER`. Review logs privately. |
| User services don't start after a reboot | `loginctl show-user "$USER" -p Linger` should report `Linger=yes`. |
| Immich or Nextcloud can't reach its database | Check the affected application's health and database unit; use [database access](#database-access) for credential repair. |
| A Samba share refuses your login | Use the Samba password. See the [network shares manual](MODULE_COMMANDS.md#network-shares) for the terminal password command. |
| Grafana works but SMART metrics are missing | SMART is optional. Check the [monitoring targets](MODULE_COMMANDS.md#monitoring). |

From the checkout, `scripts/check.sh` builds the expected container set from `SERVICES_ENABLED` (the services saved by module selection) and the optional services explicitly enabled through `SERVICES_OPTIONAL` or `optional/enabled`. It follows each selected Quadlet's `Requires=` dependencies, then compares those expected container names with Podman's installed and running containers. It reports missing or stopped required services, unhealthy containers with a `HealthCmd=`, unexpected containers, and known services intentionally left disabled. Web apps keep their own HTTP readiness checks, so a running container alone does not count as a working feature. `scripts/drift.sh` compares the running server with the checkout. For deployment previews, image updates, rollback and recovery, see the [runbook](RUNBOOK.md). See also the [Troubleshooting wiki](https://github.com/stingrayzboy/dominara/wiki/Troubleshooting) and [hardware extras](https://github.com/stingrayzboy/dominara/wiki/Extras).
