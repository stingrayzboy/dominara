# Runbook

Data lives under `~/homeserver` (data, appdata, media, jellyfin) and `~/homelab/monitoring`.
Config lives in this repo. **The repo does not contain your data**: photos, Nextcloud files and
the databases are backed up by `scripts/setup-backup.sh` to a USB drive (step 10, optional); that is one copy in the same room, so see "Known gaps".

## Where things are

| What | Path on the server | Irreplaceable? |
| --- | --- | --- |
| Photos (Immich library, plus nightly DB dumps in `backups/`) | `~/homeserver/data/photos` | **yes** |
| Nextcloud files | `~/homeserver/data/nextcloud` | **yes** |
| Immich and Nextcloud databases | `~/homeserver/appdata/{immich,nextcloud}/postgres` | **yes** |
| Nextcloud app (`html`) | `~/homeserver/appdata/nextcloud/html` | config only |
| Media (movies, TV, music, home videos) | `~/homeserver/media` | replaceable, except home videos |
| Jellyfin config and cache | `~/homeserver/jellyfin` | rebuildable, slow |
| Grafana (dashboards live in `grafana.db`) | `~/homelab/monitoring/grafana` | nice to keep |
| Prometheus data (30 day retention) | `~/homelab/monitoring/prometheus/data` | no |
| Secrets | `~/homeserver/appdata/**/*.env` | **yes, keep a copy in a password manager** |
| Backup drive (restic repository, `/mnt/backup/restic`; the whole server, about 200 GB) and its password (`~/homeserver/appdata/backup/restic-password`) | the USB drive | **the password: keep a copy in a password manager. Without it the backup cannot be read** |

## Rebuild from a bare Ubuntu LTS install

1. **User and base packages.** Create user `<user>`, then
   `sudo apt install podman git curl pciutils samba smbclient smartmontools rsync ffmpeg vainfo`. Check the disk: `sudo vgs` should show `VFree` near 0; if the
   installer left half the disk unallocated, run `sudo lvextend -r -l +100%FREE /dev/ubuntu-vg/ubuntu-lv`. After the clone, `scripts/preflight.sh` checks all of this (and that every `/etc/fstab` drive is mounted and 20 GB is free); `bootstrap.sh` will not run until it passes. For a GPU, add the driver for your hardware
   (Intel: `intel-media-va-driver`; AMD: `mesa-va-drivers`; NVIDIA: see `docs/HARDWARE_ACCELERATION.md`).
2. **Linger**, so user services run at boot: `sudo loginctl enable-linger <user>`.
3. **Tailscale.** Install it and run `sudo tailscale up`.
4. **Data.** With a [backup](../modules/backup/README.md): skip steps 5 to 7 and use `backup/restore-server.sh`. It does packages, data, settings, databases and services in one go and was drilled on a VM. Plug in the backup drive, save the backup password from your password manager as `~/homeserver/appdata/backup/restic-password` (mode 600), and run `restore-server.sh --mode disaster` (plan) then `--apply`. Without a backup: start empty and continue with step 5.
5. **Everything else, in one script:** from a clone of this repo, `scripts/bootstrap.sh` creates the folders and owners, copies the Prometheus, Loki, Alloy and Grafana configs and dashboards and the service files, sets Jellyfin's address, **asks for the passwords** (or generates them and shows them once; it never overwrites an existing file) and starts everything. Restoring from a backup? Put back the old env files first: the databases keep the passwords they were created with. `scripts/check.sh` then says "All good".
6. **Or push from another computer:** run `scripts/deploy.sh` to preview the configured host and changes. After checking them, type `scripts/deploy.sh --apply --confirm-host user@address` with the intended destination. A mismatch stops before connecting. This records the previous and intended unit state, creates missing password files, pulls images, restarts changed units and checks each service. The recovery record stays under `~/.local/state/<command>/deployments/` on the server.
7. **Logs and dashboards are loaded from files** (`monitoring/grafana/provisioning`): nothing to import except dashboard 1860, if you want it.
8. **Samba:** copy `host/smb.conf.example` to `/etc/samba/smb.conf` and review it (passwords and
   some lines were stripped), then `sudo smbpasswd -a <user>` and `sudo systemctl restart smbd`.
9. **SMART:** for the Grafana disk-health panels run `scripts/setup-smart.sh` (it finds your NVMe and SATA disks and installs the exporter for them; verified on NVMe and SATA). For the weekly self-tests and mail alerts as well: `sudo apt install smartmontools`, copy `host/smartd.conf.example` to `/etc/smartd.conf` (set your disk by its permanent name from `ls /dev/disk/by-id/`, never `sda`), `sudo systemctl enable --now smartmontools`, and put `host/system/smartctl-exporter.container` in `/etc/containers/systemd/`, then `sudo systemctl daemon-reload && sudo systemctl start smartctl-exporter`. Its image is pinned by tag and digest in the repo (v0.15.0). Replace `YOUR_DISK` in both `/etc/smartd.conf` and the exporter unit with `sed` (three places).
10. **Backup (optional, recommended):** skip it and nothing else changes. With a USB drive attached, run `scripts/setup-backup.sh` **yourself, at the keyboard**. Before confirmation, check the displayed stable `/dev/disk/by-id` path, model, serial, capacity and partition/mount list. Setup rechecks the device identity and mount state before each formatting command and aborts if they change. Then `systemctl --user start --no-block homeserver-backup.service` for the first run, and `scripts/drift.sh` should show section 7 green.
11. **CPU cap (optional; recommended on a small mini PC, declined on mine):** `sudo install -m 644 host/system/homeserver-cpu-cap.service /etc/systemd/system/ && sudo systemctl daemon-reload && sudo systemctl enable --now homeserver-cpu-cap`. It turns turbo off and lowers the power limits so the CPU cannot spike past what a small case can cool. Mine shut itself off twice under a backup until this was in place (see the wiki, Backups).
12. **Web console (optional):** Add the `console` module for Cockpit on port 9091. See the [console commands](MODULE_COMMANDS.md#administration-console) for the URL and health check.
13. **Check:** `podman ps` shows every container `healthy`, Jellyfin loads on :8096, Immich on :2283,
   Nextcloud on :8081, Grafana on :3000.

## Updating an image

Use `dominara update` to refresh Dominara and APT indexes and preview package and image changes. It tells you to run `dominara upgrade` when it finds updates. Upgrade applies eligible forward patch image updates described by the installed release, saves old unit files and checks service health. Other major/minor image changes and database image migrations remain manual. The Immich v3→v4 release includes a client compatibility prompt and a verified database dump before it migrates; see [Immich v4 migration](IMMICH_V4_MIGRATION.md). Over SSH, app upgrades can proceed after confirmation while host package upgrades are deferred to a local console. For older installations, use the installer once as described in [Manage your server](MANAGE.md#update-metadata-and-upgrade-app-images). Read app release notes and confirm a restorable backup before accepting an update.

1. Change the tag in `quadlet/<service>.container`. Immich and Nextcloud: read their release
   notes first, and take a backup. Jump one Nextcloud major at a time.
2. `git commit`, then `scripts/deploy.sh` to preview and `scripts/deploy.sh --apply --confirm-host user@address` to ship.
3. Watch `podman ps` until the unit is healthy. Jellyfin updates itself weekly (Sunday ~04:00).

## Release signature failures

If `install.sh` reports a missing, invalid, untrusted or expired release signature, stop and do not extract the archive manually. Confirm that the selected tag is a published Dominara release and that its workflow has finished uploading all four signed assets. If the assets are absent, an authorized maintainer can rerun **Sign release artifacts** for that published tag after checking the release source. If a signature is invalid or expired, do not replace the pinned key with a key downloaded from the release page; contact the maintainer and wait for a correctly signed release. The recovery and key-rotation procedure is in [release signing](RELEASE_SIGNING.md).

## Rolling back

- A failed or bad deploy: use the deployment ID printed by `scripts/deploy.sh`. Preview the recorded state first:
  `scripts/deploy.sh --rollback ID`. If it reports that the live files still match either the recorded previous or intended state, and you want to restore the previous unit files, run
  `scripts/deploy.sh --rollback ID --apply --confirm-host user@address` with the same configured host. The command refuses if a managed file changed to an unrecorded state. It restores only the recorded Quadlet and auto-update timer files, reloads systemd, and restores which affected user services were active before deployment. It keeps machine-specific `*.d` overrides, secrets, images and application data. The record is retained so an interrupted rollback can be retried.
- Rollback does not undo an application's data migration and does not remove images. If an updated Immich or Nextcloud image migrated its database, restore a verified backup instead of restarting the old image against the migrated database. A missing old image may need to be pulled from its registry; a failed restore or unit start remains recorded and needs manual diagnosis.
- Run `scripts/drift.sh` after a rollback. The server will differ from git until you also revert or adjust the checkout and deploy the intended version.
- A bad tag: `git revert <commit>`, then preview and run `scripts/deploy.sh --apply --confirm-host user@address`. Databases that already
  migrated forward (Immich, Nextcloud) cannot go back: restore their backup.
- A bad Jellyfin auto-update: Podman rolls the unit back if it is not healthy after restart. To
  check: `journalctl --user -u podman-auto-update.service -n 50`.

## Rebuild test (do this once, then yearly)

Rebuild onto a spare disk or VM using only this repo and a backup, and note the time:
- [ ] `scripts/preflight.sh` says "Storage is fully available" before `bootstrap.sh` is run
- [ ] All containers healthy
- [ ] A known photo opens in Immich, a known file opens in Nextcloud
- [ ] An SMB share mounts from the Mac
- [ ] Time to done: ______

## Known gaps

- **The backup is one copy, in the same room.** Nightly to a USB drive, tested by a weekly restore test, but a fire, theft or power surge takes both. An offsite copy (Backblaze B2, or a machine on Tailscale) is not built. The drive is a single 5400 rpm disk: watch it with SMART like the SSD.
- SMART is monitored (`smartd` plus `smartctl-exporter` into Prometheus), but nothing alerts you: `smartd` mails `root`, which goes nowhere without a mail setup, and I have not checked for Grafana alert rules.
- The server's SSH, SMB and system packages are set up by hand. This runbook is how to redo them.
