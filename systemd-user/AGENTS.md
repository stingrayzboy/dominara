# User systemd unit changes

Check the owning module manifest and installation path when changing a service or timer. Preserve opt-in schedules and removal ownership. Validate matching service and timer names, effective settings and actual execution under the user manager.

Use the [backup](../modules/backup/AGENTS.md) or [monitoring](../modules/monitoring/AGENTS.md) instructions as applicable. Use a booted disposable VM for real timer, lingering or reboot checks.
