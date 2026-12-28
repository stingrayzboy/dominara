#!/usr/bin/env bash
# Enable Intel GuC/HuC firmware for Jellyfin's optional low-power H.264 encoder.
#   scripts/setup-intel-lowpower.sh            apply (asks first)
#   scripts/setup-intel-lowpower.sh --yes       apply after another explicit confirmation
#   scripts/setup-intel-lowpower.sh --dry-run   preview only
#   scripts/setup-intel-lowpower.sh --verify    read HuC status after reboot
#   scripts/setup-intel-lowpower.sh --check     silently return success only when HuC is running
# This prepares the host and never reboots it. Jellyfin's low-power checkbox stays a separate choice.
set -euo pipefail
[ "$(id -u)" != 0 ] || { echo "Run as your normal user, not root (sudo is used for host changes)." >&2; exit 1; }
here="$(cd "$(dirname "$0")" && pwd)"; root="$(cd "$here/.." && pwd)"
yes=0; dry=0; verify=0; check=0
for a in "$@"; do case "$a" in --yes) yes=1 ;; --dry-run) dry=1 ;; --verify) verify=1 ;; --check) check=1 ;; -h|--help) awk 'NR>1 && /^#/ {sub(/^# ?/,""); print; next} NR>1 {exit}' "$0"; exit 0 ;; *) echo "unknown option: $a (try --help)" >&2; exit 2 ;; esac; done
say() { printf '%s\n' "$*"; }
CONF=/etc/modprobe.d/99-homeserver-intel-lowpower.conf

huc_status() {
  sudo sh -c 'for f in /sys/kernel/debug/dri/*/gt*/uc/huc_info /sys/kernel/debug/dri/*/i915_huc_load_status; do
    [ -r "$f" ] || continue
    grep -i status "$f" | head -1
  done' 2>/dev/null | awk 'BEGIN {s="not-running"; seen=0} tolower($0) ~ /status/ {seen=1} /RUNNING|running/ {s="running"} END {if (!seen) s="unknown"; print s}'
}

if [ "$verify" = 1 ] || [ "$check" = 1 ]; then
  status="$(huc_status)"
  if [ "$status" = running ]; then [ "$check" = 1 ] || say "Intel HuC firmware is running."; exit 0; fi
  if [ "$check" = 1 ]; then [ "$status" = not-running ] && exit 1; exit 2; fi
  say "Intel HuC firmware status is $status. After reboot, check: sudo dmesg | grep -E 'i915|xe'" >&2
  exit 1
fi

command -v lspci >/dev/null 2>&1 || { echo "lspci is missing; install pciutils first. Nothing was changed." >&2; exit 1; }
lspci -knn 2>/dev/null | grep -iE 'VGA|3D|Display' | grep -qi 'Intel' || { say "No Intel graphics device was found. Nothing was changed."; exit 0; }
lspci -knn 2>/dev/null | grep -A4 -iE 'VGA|3D|Display' | grep -qE 'Kernel driver in use: i915' || { say "Intel graphics is not using the i915 driver. Nothing was changed."; exit 1; }

status=unknown
[ "$dry" = 1 ] || status="$(huc_status)"
if [ "$status" = running ]; then say "Intel HuC firmware is already running. Nothing to do."; exit 0; fi

conf_dir=/etc/modprobe.d
if [ -e "$conf_dir/99-homeserver-intel-lowpower.conf" ]; then
  grep -qx 'options i915 enable_guc=2' "$conf_dir/99-homeserver-intel-lowpower.conf" || { echo "$conf_dir/99-homeserver-intel-lowpower.conf exists with different contents; leaving it alone." >&2; exit 1; }
  have_conf=1
else have_conf=0; fi

existing="$(grep -RhoE '^[[:space:]]*options[[:space:]]+i915[[:space:]].*enable_guc=[^[:space:]]+' /etc/modprobe.d 2>/dev/null | grep -oE 'enable_guc=[^[:space:]]+' || true)"
cmdline="$(grep -oE 'i915\.enable_guc=[^[:space:]]+' /proc/cmdline 2>/dev/null | sed 's/^i915\.//' || true)"
values="$(printf '%s\n%s\n' "$existing" "$cmdline" | sed '/^$/d' | sort -u)"
if [ -n "$values" ]; then
  [ "$values" = enable_guc=2 ] || { echo "An i915 enable_guc setting already exists with a different or ambiguous value. Review it manually; nothing was changed." >&2; exit 1; }
  have_conf=1
fi

say "Intel low-power setup preview:"
say "  update apt's package list and install/update linux-firmware"
[ "$have_conf" = 1 ] || say "  add $CONF with: options i915 enable_guc=2"
say "  rebuild initramfs and GRUB; reboot manually when the server is idle"
say "  after reboot, verify HuC status before enabling Jellyfin's low-power checkbox"
if [ "$dry" = 1 ]; then say "Dry run: nothing was changed."; exit 0; fi
if [ "$yes" = 0 ]; then
  [ -t 0 ] || { echo "No keyboard to ask with. Run again with --yes after reviewing the preview." >&2; exit 1; }
  printf 'Apply these host changes? [y/N] '; read -r ans
  case "$ans" in y|Y|yes|Yes) ;; *) say "Nothing was changed."; exit 0 ;; esac
fi

"$root/scripts/preflight.sh"
sudo apt-get update
sudo NEEDRESTART_SUSPEND=1 NEEDRESTART_MODE=a DEBIAN_FRONTEND=noninteractive apt-get install -y linux-firmware
if [ "$have_conf" = 0 ]; then
  printf '%s\n' 'options i915 enable_guc=2' | sudo tee "$CONF" >/dev/null
fi
sudo update-initramfs -u
sudo update-grub
say "Intel GuC/HuC setup is prepared. Reboot when the server is idle: sudo reboot"
say "After reboot, run: scripts/setup-intel-lowpower.sh --verify"
say "Then enable Jellyfin's Intel low-power H.264 checkbox and test a transcode. If playback fails, turn it back off; VAAPI can remain enabled."
