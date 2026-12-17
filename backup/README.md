# Backup and recovery scripts

For setup and routine checks, start with the [backup module guide](../modules/backup/README.md).

| Script | Purpose |
| --- | --- |
| [`backup.sh`](backup.sh) | Create the restic snapshot and record the latest result. |
| [`verify.sh`](verify.sh) | Run a restore test and record the last successful verification. |
| [`restore.sh`](restore.sh) | Browse snapshots and restore files to an empty destination. |
| [`restore-server.sh`](restore-server.sh) | Plan or perform a full server recovery. Follow the [runbook](../docs/RUNBOOK.md#rebuild-from-a-bare-ubuntu-lts-install). |
| [`host-snapshot.sh`](host-snapshot.sh) | Capture selected host configuration for recovery. |
