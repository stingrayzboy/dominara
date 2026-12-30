# Back up your server to USB

Choose **Back up the server to a USB drive** during setup, or run `dominara add backup`. The module uses restic for nightly encrypted snapshots and a weekly restore test.

1. Attach the intended USB drive. The setup can erase the selected drive when preparing it, so verify the displayed stable device path, model, serial, capacity and partition/mount list, and use a drive with no data you need to keep. Setup rechecks identity and mount state before each formatting command and aborts if they change. Save the encryption password privately; you need it to restore.
2. After installation, follow `dominara next` to start the first backup. It can take a long time. On the maintainer's mini PC it caused two thermal shutdowns; watch the first run and check cooling on small machines.
3. Check `dominara exec backup status` for both the most recent backup outcome and the last successful restore test. Use `dominara exec backup history` for job results. Keep the drive attached for the scheduled jobs.

One USB copy in the same room won't protect against fire or theft. The tools have been tested in VMs; backup remains paused on the maintainer's mini PC.

For file recovery, see the [backup commands](../../docs/MODULE_COMMANDS.md#backup). Restore to a new empty folder outside live data and the backup drive. For a full rebuild with databases, use the [recovery runbook](../../docs/RUNBOOK.md#rebuild-from-a-bare-ubuntu-lts-install). Removing this module keeps the drive, restic repository and encryption password file.
