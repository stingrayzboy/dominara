# backup: encrypted snapshots and recovery

## Scope

Start with `backup/backup.sh` for nightly snapshots, `backup/verify.sh`
for weekly restore tests, or `backup/restore.sh` for file recovery.
Check `modules/backup/module.conf` for
retained credentials and timers before changing removal.

## Safety

- One encrypted USB copy in the same room is not offsite protection.
  Report the last successful restore test, not just the last backup time.
  Treat restic warning status 2 as failure; never advance a success stamp.
- Run reads of container-owned data through `podman unshare`. Plain `du`
  can report 4 KB when it cannot traverse files. Preserve database dumps,
  host snapshots and receipt-scoped staging exclusions; a category reader
  is not authority to exclude the entire download tree.
- Never format a disk containing data. Use a loop device on a disposable VM
  for destructive tests. Confirm permanent drive identity and mount first.
  Keep the repository and encryption password even on module deletion.
- Restore to a new empty folder outside `~/homeserver`. Database loads
  replace data and require typed confirmation. For whole-server rebuilds
  use `backup/restore-server.sh` in plan mode first. Distinguish disaster
  recovery from cloning with a new identity. Never restore over live data.
  The owner supplies the password privately from their password manager.

## Verification

Run `bash tests/local-ci.sh backup verify restore restore-server` and add
`snapshot`, `setup-backup` or `backup-ops` when relevant. Check failure
paths with missing media, unreadable files and interrupted restores.
See the [runbook](../../docs/RUNBOOK.md) for the recovery sequence.
