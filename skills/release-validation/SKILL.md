---
name: release-validation
description: Use for image pins, Quadlet validation, release packaging, deployment checks or rollback planning.
---

# Validate a release

Identify the candidate commit and what is being validated. An image edit
needs the unit checks below; a packaging change needs an archive check.
Use the full sequence for a release candidate. Validation alone does not
authorize publishing or connecting to a server.

## Image or unit change

Run `bash tests/local-ci.sh safety static render`. A passing pin check
validates syntax; it cannot confirm availability or image identity.
Prefer `quay.io`, then the project's `ghcr.io`, then `docker.io` if needed.
Confirm tag availability and supported architectures. When switching
registries compare `linux/amd64` digests, not just tag names. Check release
notes for migrations. Nextcloud advances one major version at a time.
Require a verified restorable backup before an upgrade.

On a disposable Linux VM, generate units without installing them:

```bash
QUADLET_UNIT_DIRS="$PWD/quadlet" \
  /usr/lib/systemd/system-generators/podman-system-generator -dryrun -user
```

Inspect generator errors and expected services. Use `grep -a` if filtering.
This alone does not validate installed drop-ins or `[Install]`. Verify
effective UID/GID, new private directory access, shared labels, bridge DNS
and listeners. Host networking needs a reason. Check both IPv4 and IPv6
loopback. Restart dependent units together: `Requires=` propagates restarts.

## Release candidate

1. Run `bash tests/local-ci.sh` and inspect failures and skips. The runner
   uses tracked files, including staged additions. Never bypass hooks.
2. On a disposable Ubuntu Server use the [host checks](../../docs/contracts/host.md)
   before installing. Check `scripts/check.sh`, then
   `podman inspect <name> --format '{{.State.Health.Status}}'` and a real
   feature operation. `podman exec` alone misses health-command quoting.
   systemd owns restarts, even when Podman reports no restart policy.
3. Run `bash tests/local-ci.sh deploy drift` for remote workflow changes.
   For an approved target, check `scripts/drift.sh`. Even the preview in
   `scripts/deploy.sh` contacts the host. Stop on a failed preview or a
   target mismatch. For an authorized apply, type `--confirm-host user@address`
   independently of the configured destination. A changed unit with
   an older running process is drift. Protect credentials in diagnostic
   output. Copy a script to the host or use `ssh host 'bash -s' < script.sh`
   with stdin-consuming commands redirected. Do not rely on zsh word
   splitting or use `path` as a variable in zsh.
4. Verify rollback using the [runbook](../../docs/RUNBOOK.md). A migrated
   database may need a matching restore; reverting the image alone can fail.
5. Run `bash tests/local-ci.sh install` for installer and release changes.
   GitHub Releases supplies the version tag and the source archive. For an
   approved release candidate, inspect the archive from the intended tag
   for the changed files and verify an install on a disposable VM. A valid
   checksum cannot detect an omission.

Report the commit, image versions, environment and result for each relevant
check. Mark failed or unverified checks explicitly. A sandbox pass cannot
establish readiness for an untested migration or rollback.
