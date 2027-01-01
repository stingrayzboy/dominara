# Change server settings

Use settings for port numbers, network access, storage, service limits, monitoring retention and backup schedules. The `*.example.conf` files in this directory list accepted values and defaults. Leave those files intact and put your changes in an override.

## Find the setting

| To change… | Override file | Available settings |
| --- | --- | --- |
| Host name, address or profile | `host.conf` | [Host defaults](host.example.conf) |
| Storage paths, ownership or minimum free space | `storage.conf` | [Storage defaults](storage.example.conf) |
| Ports or who can reach an app | `network.conf` | [Network defaults](network.example.conf) |
| Enabled services, memory limits or the AI chat backend | `services.conf` | [Service defaults](services.example.conf) |
| Metrics or log retention | `monitoring.conf` | [Monitoring defaults](monitoring.example.conf) |
| Backup mount, schedule or retention | `backup.conf` | [Backup defaults](backup.example.conf) |

## Edit, validate and apply

1. On the server, add a `KEY=value` line to the corresponding file under `~/.config/homeserver/`. For an override specific to this checkout, use `config/local/` instead. A checkout override wins over a machine override; an environment override wins for that invocation. For example, put `PORT_GRAFANA=3300` in `network.conf` or `RETAIN_DAILY=14` in `backup.conf`.
2. From the repository root, check the effective values:

   ```bash
   scripts/config.sh check
   scripts/config.sh show
   ```

   `check` reports invalid values with the file and line number. `show` includes each value's source. Files are parsed as data and never executed. Keep passwords in the private secret files; a setting can refer to a secret file path if the setting supports it.
3. Run `dominara apply` to write generated configuration. This can start services. To apply without pulling images or starting services, use `dominara apply --no-start`. Follow the output for any units that need a restart, then verify the affected app with its [module commands](../docs/MODULE_COMMANDS.md).

See the [network exposure inventory](../docs/NETWORK_EXPOSURE.md) for every listener, its default audience and how to check for unexpected exposure.

See the [platform plan](../docs/PLATFORM_PLAN.md) for the settings design.
