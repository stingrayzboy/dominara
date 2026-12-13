#!/usr/bin/env bash
# Let Jellyfin use an NVIDIA graphics card for video (NVENC): the driver, NVIDIA's container toolkit, and the description of the card that Podman reads (CDI).
#   scripts/setup-nvidia.sh            install what is missing (it asks first)
#   scripts/setup-nvidia.sh --yes      do not ask
#   scripts/setup-nvidia.sh --dry-run  say what it would do and change nothing
#   scripts/setup-nvidia.sh --undo     remove the toolkit, its package source and the card description (the driver stays: it may run your screen)
# Run as your normal user: it asks for sudo for the system parts only. Safe to run again.
#
# What it does, in order (a step that is already done is skipped):
#   1. the NVIDIA driver, the one Ubuntu recommends (ubuntu-drivers). A NEW driver needs a restart before it works; it says so at the end.
#   2. NVIDIA's own package source for the container toolkit (Ubuntu does not carry it); its signing key goes in /usr/share/keyrings
#   3. the container toolkit, and the card description /etc/cdi/nvidia.yaml (the toolkit keeps it up to date after driver updates by itself)
# It changes nothing on a machine without an NVIDIA card or inside a virtual machine, and it never touches Secure Boot, your boot menu or other operating systems.
# Verified on a Ryzen 7 5800X with an RTX 3060 Ti (Ubuntu 26.04, driver 620, toolkit 1.20): a rootless Podman container lists the card with nvidia-smi.
set -euo pipefail
[ "$(id -u)" != 0 ] || { echo "Run as your normal user, not root (it uses sudo where needed)." >&2; exit 1; }
yes=0; dry=0; undo=0
for a in "$@"; do case "$a" in --yes) yes=1 ;; --dry-run) dry=1 ;; --undo) undo=1 ;; -h|--help) awk 'NR>1 && /^#/ {sub(/^# ?/,""); print; next} NR>1 {exit}' "$0"; exit 0 ;; *) echo "unknown option: $a (try --help)" >&2; exit 2 ;; esac; done
say() { printf '%s\n' "$*"; }
: "${HS_KEYRING:=/usr/share/keyrings/nvidia-container-toolkit-keyring.gpg}"; : "${HS_APT_LIST:=/etc/apt/sources.list.d/nvidia-container-toolkit.list}"
run() { if [ "$dry" = 1 ]; then say "  would run: $*"; else "$@"; fi; }
apt_quiet() { local log; log="$(mktemp)"; sudo NEEDRESTART_SUSPEND=1 NEEDRESTART_MODE=a DEBIAN_FRONTEND=noninteractive apt-get "$@" >"$log" 2>&1 || { tail -25 "$log"; rm -f "$log"; echo "The package manager stopped. Nothing else was done." >&2; exit 1; }; rm -f "$log"; }

if [ "$undo" = 1 ]; then
  say "Removing the NVIDIA container toolkit, its package source and the card description (the driver stays)."
  run sudo rm -f /etc/cdi/nvidia.yaml "$HS_APT_LIST" "$HS_KEYRING"
  if dpkg-query -W -f='${Status}' nvidia-container-toolkit 2>/dev/null | grep -q "install ok installed"; then [ "$dry" = 1 ] && say "  would run: apt-get remove nvidia-container-toolkit" || apt_quiet remove -y -qq nvidia-container-toolkit nvidia-container-toolkit-base libnvidia-container-tools libnvidia-container1; fi
  say "Done. Jellyfin will use the processor again after:  rm ~/.config/containers/systemd/jellyfin.container.d/20-gpu.conf  and a restart of Jellyfin."
  exit 0
fi

# ---- is this a place it can work? ----
command -v lspci >/dev/null 2>&1 || { echo "lspci is missing (sudo apt install pciutils). Nothing was changed." >&2; exit 1; }
lspci 2>/dev/null | grep -iE 'vga|3d|display' | grep -qi nvidia || { say "No NVIDIA graphics card was found on this computer. Nothing was changed."; exit 0; }
if command -v systemd-detect-virt >/dev/null 2>&1 && [ "$(systemd-detect-virt 2>/dev/null || true)" != none ]; then say "This is a virtual machine: the card cannot be used from here. Nothing was changed."; exit 0; fi
codename_ok="$(. /etc/os-release 2>/dev/null; printf '%s' "${ID:-}")"; [ "$codename_ok" = ubuntu ] || say "Note: this is not Ubuntu. The steps are tested on Ubuntu Server only."
command -v ubuntu-drivers >/dev/null 2>&1 || { say "(ubuntu-drivers is missing; it will be installed with the driver step)"; }

have_driver=0; [ -e /proc/driver/nvidia/version ] && have_driver=1
have_tk=0; dpkg-query -W -f='${Status}' nvidia-container-toolkit 2>/dev/null | grep -q "install ok installed" && have_tk=1
have_cdi=0; { [ -e /etc/cdi/nvidia.yaml ] || [ -e /var/run/cdi/nvidia.yaml ]; } && have_cdi=1
say "NVIDIA card found. What is already there:  driver: $([ "$have_driver" = 1 ] && echo yes || echo no)   container toolkit: $([ "$have_tk" = 1 ] && echo yes || echo no)   card description: $([ "$have_cdi" = 1 ] && echo yes || echo no)"
if [ "$have_driver" = 1 ] && [ "$have_tk" = 1 ] && [ "$have_cdi" = 1 ]; then say "Everything is in place. Nothing to do."; exit 0; fi
say "This will add: $([ "$have_driver" = 1 ] || echo "the NVIDIA driver (a restart is needed afterwards); ")$([ "$have_tk" = 1 ] || echo "NVIDIA's package source and its container toolkit; ")the card description for Podman."
if [ "$yes" = 0 ] && [ "$dry" = 0 ]; then
  [ -t 0 ] || { echo "No keyboard to ask with. Run it again with --yes to go ahead." >&2; exit 1; }
  printf 'Go on? [y/N] '; read -r ans; case "$ans" in y|Y|yes|Yes) ;; *) say "Nothing was changed."; exit 0 ;; esac
fi

need_restart=0
say "1/3 The driver"
if [ "$have_driver" = 1 ]; then say "  already loaded"
elif dpkg -l 2>/dev/null | grep -qE '^ii +nvidia-driver-'; then say "  already installed; it loads after a restart"; need_restart=1
else
  [ "$dry" = 1 ] && say "  would run: ubuntu-drivers install" || { apt_quiet install -y -qq ubuntu-drivers-common; sudo NEEDRESTART_SUSPEND=1 NEEDRESTART_MODE=a DEBIAN_FRONTEND=noninteractive ubuntu-drivers install >/dev/null 2>&1 || { echo "ubuntu-drivers could not install a driver. Nothing else was done." >&2; exit 1; }; }
  need_restart=1
fi
say "2/3 NVIDIA's package source and the container toolkit"
if [ "$have_tk" = 1 ]; then say "  already installed"
else
  if [ "$dry" = 1 ]; then say "  would add NVIDIA's package source and install nvidia-container-toolkit"
  else
    apt_quiet install -y -qq curl gpg ca-certificates
    sudo install -d -m 755 "$(dirname "$HS_KEYRING")"
    curl -fsSL https://nvidia.github.io/libnvidia-container/gpgkey | sudo gpg --batch --yes --dearmor -o "$HS_KEYRING"
    curl -fsSL https://nvidia.github.io/libnvidia-container/stable/deb/nvidia-container-toolkit.list | sed "s#deb https://#deb [signed-by=$HS_KEYRING] https://#g" | sudo tee "$HS_APT_LIST" >/dev/null
    sudo apt-get update -qq >/dev/null 2>&1 || true
    apt_quiet install -y -qq nvidia-container-toolkit
  fi
fi
say "3/3 The card description for Podman"
if [ "$dry" = 1 ]; then say "  would run: nvidia-ctk cdi generate --output=/etc/cdi/nvidia.yaml"
elif [ "$have_driver" = 1 ] || [ "$need_restart" = 0 ]; then sudo install -d -m 755 /etc/cdi; sudo nvidia-ctk cdi generate --output=/etc/cdi/nvidia.yaml >/dev/null 2>&1 && say "  /etc/cdi/nvidia.yaml written" || say "  could not write it yet; the toolkit does it by itself after the restart"
else say "  the toolkit writes it by itself once the new driver is running (after the restart)"; fi

say ""
# started by the wizard (HS_WIZARD_RUN=1): it says what comes next itself, so only the restart is named here
if [ "$need_restart" = 1 ]; then
  say "A RESTART IS NEEDED before the new driver works:  sudo reboot"
  [ -n "${HS_WIZARD_RUN:-}" ] || say "Then run  scripts/bootstrap.sh  (or  dominara repair ) so Jellyfin is given the card. After that, in Jellyfin: Dashboard > Playback > Transcoding > Nvidia NVENC."
else
  [ -n "${HS_WIZARD_RUN:-}" ] || say "Done. Run  scripts/bootstrap.sh  so Jellyfin is given the card. Then, in Jellyfin: Dashboard > Playback > Transcoding > Nvidia NVENC."
fi
