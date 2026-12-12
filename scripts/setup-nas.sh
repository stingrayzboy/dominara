#!/usr/bin/env bash
# Share this server's folders on your network (Samba). It installs only Samba itself: no test client, no disk-health tools (those are separate Extras).
#   scripts/setup-nas.sh            install and start it
# Run as your normal user: it asks for sudo for the system parts only. Safe to run again: a smb.conf that already shares your folders is left alone.
# Windows and Mac then see the server as a drive with Movies, TV, Music, Shared and Home Videos folders. To remove it again: scripts/module.sh remove nas
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; root="$here/.."
[ "$(id -u)" != 0 ] || { echo "Run as your normal user, not root (it uses sudo where needed)." >&2; exit 1; }
say() { printf '%s\n' "$*"; }
say "1/3 Package: samba"
# the package manager's own output goes to a file and is shown only if it fails (needrestart's screens are suspended for this one command)
apt_log="$(mktemp)"
sudo NEEDRESTART_SUSPEND=1 NEEDRESTART_MODE=a DEBIAN_FRONTEND=noninteractive apt-get install -y -qq samba >"$apt_log" 2>&1 || { tail -25 "$apt_log"; rm -f "$apt_log"; echo "The packages could not be installed (see above). Nothing else was changed." >&2; exit 1; }
rm -f "$apt_log"
say "2/3 Your folders as shares"
# the shares point at these folders: make sure they exist, whatever else was chosen (the media module makes the same ones)
mkdir -p "$HOME/homeserver/media/movies" "$HOME/homeserver/media/tv" "$HOME/homeserver/media/music" "$HOME/homeserver/media/homevideos" "$HOME/homeserver/shared"
if sudo grep -q '^\[Movies\]' /etc/samba/smb.conf 2>/dev/null; then say "  /etc/samba/smb.conf already shares them: left alone"
else
  # the file the package made is kept beside it, so removing this module can put it back
  if [ -f /etc/samba/smb.conf ] && [ ! -e /etc/samba/smb.conf.before-homeserver ]; then sudo cp -p /etc/samba/smb.conf /etc/samba/smb.conf.before-homeserver; fi
  sudo install -m 644 "$root/host/smb.conf.example" /etc/samba/smb.conf
  sudo sed -i "s/YOUR_USER/$(id -un)/g" /etc/samba/smb.conf
  sudo testparm -s >/dev/null 2>&1 || { echo "  the new smb.conf did not pass testparm: look at it with  sudo testparm -s" >&2; exit 1; }
  say "  written"
fi
say "3/3 Starting"
# the shared config turns NetBIOS off, so nmbd (which the package starts by itself) would only sit there doing nothing
sudo systemctl disable --now nmbd.service >/dev/null 2>&1 || true
sudo systemctl enable --now smbd.service >/dev/null 2>&1 || true
sudo systemctl restart smbd.service
if [ -t 0 ] && [ -t 1 ]; then say "Choose the Samba password (it is separate from your login password):"; sudo smbpasswd -a "$(id -un)"
else say "Set the Samba password yourself:  sudo smbpasswd -a $(id -un)"; fi
say "Done. Connect from a Mac or PC to  smb://$(hostname -I 2>/dev/null | awk '{print $1}')  (Windows: \\\\that-address)."
