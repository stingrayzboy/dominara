# Host operations

Use only on an identified, approved target. Start with the
[installation guide](../../README.md) or [recovery runbook](../RUNBOOK.md)
for the operation at hand.

- **Storage:** check `lsb_release -d`, SSH and `sudo vgs`. Guided LVM can
  leave half the drive unallocated. Use `/dev/disk/by-id/`, not `sda`.
  Stop if `scripts/preflight.sh` fails. Get separate approval for resizing,
  formatting, editing fstab, system upgrades, reboot or interrupting access.
- **Hardware:** inspect `lspci -nn`, `/dev/dri`, `nvidia-smi` and actual
  group access. The mini PC and gaming rig have different CPUs and GPUs.
  One successful probe says nothing about another host. New detection
  logic requires a new `tests/fixtures/machines/` fixture and probe test.
- **Heat:** a shutdown can leave no final log. A 15-second sample of 80 °C
  can miss a spike to 100 °C. On the mini PC, Intel HuC, transcode throttling
  and low-power H.264/HEVC encoding reduced heat. Offer the optional
  `host/system/homeserver-cpu-cap.service` only if the owner has not
  declined (`~/.config/homeserver/declined-cpu-cap`). Never stop a live job
  without approval.
- **Access:** protect SSH, Samba, firewall and Tailscale sessions. Cockpit
  is root-capable: install its private port 9091 override before the package.
  Inspect active subnets with `podman network inspect NAME`. Pinning a
  bridge inside Podman's automatic allocation pool makes the first install
  order significant: a media-first install once took Immich's pinned
  subnet. Use bridge DNS and automatic allocation for new networks.
  Never broadcast discovery requests to identify a specific machine.
- **Verification:** confirm user lingering, then `scripts/check.sh` for the
  chosen services. Test each optional feature independently. Do not infer
  a backup restore, hardware transcode or client login from service status.
