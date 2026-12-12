#!/usr/bin/env bash
# A web page to manage this server (Cockpit): updates, disks, services and a terminal in your browser, on port 9091.
#   scripts/setup-console.sh        install and start it
# Run as your normal user: it asks for sudo for the system parts only. Safe to run again. To remove it again: scripts/module.sh remove console
# Security: a stock Ubuntu Server has no firewall, and Cockpit listens on every network interface: never forward port 9091 on your router.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; root="$here/.."
[ "$(id -u)" != 0 ] || { echo "Run as your normal user, not root (it uses sudo where needed)." >&2; exit 1; }
say() { printf '%s\n' "$*"; }
say "1/2 Settings (port 9091) and packages"
sudo install -d /etc/systemd/system/cockpit.socket.d /etc/cockpit
sudo install -m 644 "$root/host/system/cockpit.socket.d/listen.conf" /etc/systemd/system/cockpit.socket.d/listen.conf
sudo install -m 644 "$root/host/system/cockpit.conf" /etc/cockpit/cockpit.conf
# the package manager's own output goes to a file and is shown only if it fails (needrestart's screens are suspended for this one command)
apt_log="$(mktemp)"
sudo NEEDRESTART_SUSPEND=1 NEEDRESTART_MODE=a DEBIAN_FRONTEND=noninteractive apt-get install -y -qq cockpit cockpit-podman cockpit-storaged cockpit-packagekit >"$apt_log" 2>&1 || { tail -25 "$apt_log"; rm -f "$apt_log"; echo "The packages could not be installed (see above). Nothing else was changed." >&2; exit 1; }
rm -f "$apt_log"
say "2/2 Starting"
sudo systemctl daemon-reload && sudo systemctl enable --now cockpit.socket
say "Done. Open  https://$(hostname -I 2>/dev/null | awk '{print $1}'):9091  and sign in with this server's own login."
