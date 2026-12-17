# Manage your server

Run these commands on the server. Replace `<command>` with the installed command named in [brand.conf](../brand.conf).

## Find your apps and finish setup

Start with `<command> status` for installed modules and addresses, or `<command> next` for the **Your turn** checklist. The checklist is also saved as `~/SERVER-NEXT-STEPS.txt`; if `qrencode` is installed, phone-friendly steps can include a QR code. Use the addresses shown there if you've changed ports or network settings.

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
| `<command>` | Guided setup on a new server, or the server menu on an existing one. |
| `<command> status` / `<command> next` | Show installed services and their URLs, or list remaining setup steps. |
| `<command> add [MODULE]` / `<command> remove [MODULE]` | Choose a module by name or use the interactive list. |
| `<command> repair` | Start installed modules that aren't running. |
| `<command> hardware` | Review optional hardware setup, such as NVIDIA acceleration for Jellyfin or SMART disk health. |
| `<command> probe [--ai]` | Report machine details and, with `--ai`, suitability for local models. |
| `<command> apply` | Apply [settings](../config/README.md). See `--no-start`, `--no-secrets` and `--address IP`. |
| `<command> exec MODULE VERB` | Run an app-specific command; see the [module manual](MODULE_COMMANDS.md). |
| `<command> db APP VERB` | Manage the Immich or Nextcloud database; see [Database access](#database-access). |
| `<command> module --help` / `<command> help` | Get lifecycle options or list top-level commands. |

Wizard screens support `--plain` for plain text. For changes that offer `--dry-run`, use it to preview the plan. `--yes`, where supported, skips the ordinary confirmation.

### Preview removal

`<command> remove MODULE --dry-run` shows which containers, files and packages would be removed. The default keeps your data; deletion requires typing the module name and can offer a copy first. Removal respects dependencies and keeps shared resources, borrowed paths, links and mounted drives safe. It removes only packages the project recorded as installed; older setups without receipts require `--remove-packages` to opt in. The backup drive, repository and encryption password file are kept. If interrupted, rerun the removal to finish.

### Inspect an app before changing it

Run `<command> exec` for the supported modules. `exec MODULE --help` and `exec MODULE VERB --help` work before the app is installed. For example, inspect Immich before requesting a scan:

```text
<command> exec photos check
<command> exec photos libraries
<command> exec photos scan LIBRARY_UUID --dry-run
```

Replace `LIBRARY_UUID` with the ID from `libraries`. Remove `--dry-run` and confirm to queue one external-library scan. The [Immich manual](MODULE_COMMANDS.md#photos) covers API key setup.

For contributors, the [local MCP proposal](MCP_NEXT_STEPS.md) describes how an assistant could use these checks.

### Database access

For `APP`, use `immich` or `nextcloud`. `<command> db APP shell` opens a database prompt, `dump` writes a private copy, and `reset-password` updates every consumer and verifies the new password. Database credentials are generated and kept in mode-600 files. Use the command to reset them rather than editing files by hand.

## When something stops working

| Symptom | Start with |
| --- | --- |
| A container is unhealthy or keeps restarting | `journalctl --user -u UNIT -n 100`, then `podman logs CONTAINER`. Review logs privately. |
| User services don't start after a reboot | `loginctl show-user "$USER" -p Linger` should report `Linger=yes`. |
| Immich or Nextcloud can't reach its database | Check the affected application's health and database unit; use [database access](#database-access) for credential repair. |
| A Samba share refuses your login | Use the Samba password. See the [network shares manual](MODULE_COMMANDS.md#network-shares) for the terminal password command. |
| Grafana works but SMART metrics are missing | SMART is optional. Check the [monitoring targets](MODULE_COMMANDS.md#monitoring). |

From the checkout, `scripts/check.sh` checks configured services, and `scripts/drift.sh` compares the running server with the checkout. For deployment previews, image updates, rollback and recovery, see the [runbook](RUNBOOK.md). See also the [Troubleshooting wiki](https://github.com/stingrayzboy/dominara/wiki/Troubleshooting) and [hardware extras](https://github.com/stingrayzboy/dominara/wiki/Extras).
