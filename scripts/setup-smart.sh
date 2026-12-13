#!/usr/bin/env bash
# Disk health (SMART) for the Grafana dashboard, for whatever disks this computer has: NVMe and SATA.
#   scripts/setup-smart.sh            find the disks, install the SMART exporter for them (it asks first)
#   scripts/setup-smart.sh --yes      do not ask
#   scripts/setup-smart.sh --dry-run  say what it would do, change nothing
#   scripts/setup-smart.sh --undo     remove the exporter again
# Run as your normal user: it asks for sudo for the system parts only. Safe to run again (it rewrites the unit for the disks it finds today).
#
# Why a script and not one fixed unit: the old unit named one SATA disk (a placeholder to fill in by hand) and could not read an NVMe drive at all.
# This finds the disks, passes each one into the exporter container and lets the exporter detect the type itself. NVMe health needs one more permission
# than SATA (CAP_SYS_ADMIN, for the NVMe admin command); without it the exporter starts and silently reports nothing. It is added here.
# What shows in Grafana: pass/fail, temperature, wear (NVMe: percentage used and spare; SATA: lifetime remaining), error counters, power-on time.
# Only whole internal SATA and NVMe disks are passed in (not USB drives, not partitions). It never writes to a disk: SMART is read-only.
# Verified on an NVMe drive (Ryzen 7 5800X machine, 13 December 2026). The SATA path is the one verified before on the EliteDesk.
set -euo pipefail
[ "$(id -u)" != 0 ] || { echo "Run as your normal user, not root (it uses sudo where needed)." >&2; exit 1; }
yes=0; dry=0; undo=0
for a in "$@"; do case "$a" in --yes) yes=1 ;; --dry-run) dry=1 ;; --undo) undo=1 ;; -h|--help) awk 'NR>1 && /^#/ {sub(/^# ?/,""); print; next} NR>1 {exit}' "$0"; exit 0 ;; *) echo "unknown option: $a (try --help)" >&2; exit 2 ;; esac; done
here="$(cd "$(dirname "$0")/.." && pwd)"
say() { printf '%s\n' "$*"; }
UNIT="${HS_SMART_UNIT:-/etc/containers/systemd/smartctl-exporter.container}"
TEMPLATE="$here/host/system/smartctl-exporter.container"

if [ "$undo" = 1 ]; then
  say "Removing the SMART exporter."
  if [ "$dry" = 1 ]; then say "  would stop smartctl-exporter and delete $UNIT"; exit 0; fi
  sudo systemctl stop smartctl-exporter.service 2>/dev/null || true; sudo rm -f "$UNIT"; sudo systemctl daemon-reload
  say "Done. The disk-health panels in Grafana say \"SMART not set up\" again."; exit 0
fi

command -v lsblk >/dev/null 2>&1 || { echo "lsblk is missing. Nothing was changed." >&2; exit 1; }
[ -r "$TEMPLATE" ] || { echo "Cannot find $TEMPLATE. Nothing was changed." >&2; exit 1; }
if command -v systemd-detect-virt >/dev/null 2>&1 && [ "$(systemd-detect-virt 2>/dev/null || true)" != none ]; then say "This is a virtual machine: its disks have no SMART data. Nothing was changed."; exit 0; fi

# the disks: whole internal NVMe (the controller, /dev/nvmeN) and SATA/ATA (/dev/sdX); never USB, loop or RAM disks
devs=""; names=""; id=""; declare -A src
while read -r name type tran; do
  [ "$type" = disk ] || continue
  case "$name" in
    nvme*) c="$(basename "$(readlink -f "/sys/block/$name/device" 2>/dev/null)")"; [ -e "/dev/$c" ] || continue; d="/dev/$c" ;;
    sd*) case "$tran" in sata|ata) d="/dev/$name" ;; *) continue ;; esac
         # the permanent name (letters like sda swap when a USB drive is plugged in); the container still sees /dev/$name
         for l in /dev/disk/by-id/ata-*; do [ -e "$l" ] || continue; case "$l" in *-part*) continue ;; esac; [ "$(readlink -f "$l")" = "/dev/$name" ] && { id="$l"; break; }; done ;;
    *) continue ;;
  esac
  case " $devs " in *" $d "*) continue ;; esac
  devs="$devs $d"; names="$names $name($d)"; src["$d"]="${id:-$d}"; id=""
done < <(lsblk -dno NAME,TYPE,TRAN 2>/dev/null)
devs="${devs# }"
[ -n "$devs" ] || { say "No internal NVMe or SATA disk was found. Nothing was changed."; exit 0; }
say "Disks found:$names"

img="$(sed -n 's/^Image=//p' "$TEMPLATE" | head -1)"; [ -n "$img" ] || { echo "No Image= line in $TEMPLATE. Nothing was changed." >&2; exit 1; }
tmp="$(mktemp)"; trap 'rm -f "$tmp"' EXIT
{
  echo "# Written by scripts/setup-smart.sh for the disks found at the time. Run it again after adding or removing a disk."
  echo "[Unit]"; echo "Description=SMART Metrics Exporter"; echo "Wants=network-online.target"; echo "After=network-online.target"; echo
  echo "[Container]"; echo "AddCapability=SYS_RAWIO"; echo "# NVMe health is read with an admin command, which needs this one too"; echo "AddCapability=SYS_ADMIN"
  echo "Image=$img"; echo "ContainerName=smartctl-exporter"; echo "User=0"
  for d in $devs; do echo "AddDevice=${src[$d]}:$d"; done
  echo "PublishPort=127.0.0.1:9633:9633"
  echo "# the image already starts smartctl_exporter: only its options go here"; echo "Exec=--smartctl.path=/usr/sbin/smartctl --smartctl.interval=60s --web.listen-address=:9633"
  echo; echo "[Service]"; echo "Restart=always"; echo "RestartSec=5"; echo "TimeoutStartSec=120"; echo; echo "[Install]"; echo "WantedBy=multi-user.target"
} > "$tmp"
if [ "$dry" = 1 ]; then say "Would write $UNIT:"; sed 's/^/  /' "$tmp"; exit 0; fi
if [ -e "$UNIT" ] && cmp -s "$tmp" "$UNIT"; then say "Already set up for these disks: $UNIT"; sudo systemctl is-active --quiet smartctl-exporter.service && { say "The exporter is running."; exit 0; }; fi
if [ "$yes" = 0 ]; then
  [ -t 0 ] || { echo "No keyboard to ask with. Run it again with --yes to go ahead." >&2; exit 1; }
  printf 'Install the SMART exporter for these disks (read-only)? [y/N] '; read -r ans; case "$ans" in y|Y|yes|Yes) ;; *) say "Nothing was changed."; exit 0 ;; esac
fi
sudo install -d -m 755 "$(dirname "$UNIT")"; sudo install -m 644 "$tmp" "$UNIT"; sudo systemctl daemon-reload
sudo systemctl restart smartctl-exporter.service 2>&1 | tail -3 || true
for _ in $(seq 1 20); do curl -fsS -m 3 http://127.0.0.1:9633/metrics 2>/dev/null | grep -q '^smartctl_device_smart_status' && { say "The exporter is answering with disk health. Grafana shows it within a minute."; exit 0; }; sleep 3; done
echo "The exporter started but is not reporting disk health yet. Look at: sudo journalctl -u smartctl-exporter -n 20" >&2; exit 1
