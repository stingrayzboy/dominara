# User systemd units

These units run in the installing user's systemd manager. They schedule backups and restore tests, collect GPU metrics, relay metrics for Prometheus and set the optional Podman auto-update schedule. Module-owned timers and units are installed and removed through the module lifecycle.

Use the [backup guide](../modules/backup/README.md) or [monitoring guide](../modules/monitoring/README.md) for day-to-day use. Container units are generated from [Quadlet definitions](../quadlet/README.md); system-wide units live under [host](../host/README.md).
