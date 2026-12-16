#!/usr/bin/env bash
# Install the private app launcher. Only systemd binds the privileged port.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
uid="$(id -u)"
[ "$uid" != 0 ] || { echo "Run as your normal server user." >&2; exit 1; }
"${HS_PREFLIGHT:-$root/scripts/preflight.sh}"
. "$root/lib/brand.sh"
hs_brand_load
unit=homeserver-homepage
dest="/usr/local/lib/$unit"
units=/etc/systemd/system
for file in "$dest" "$units/$unit.socket" "$units/$unit.service"; do
  [ ! -L "$file" ] || { echo "Refusing a link at $file" >&2; exit 1; }
done
if [ -e "$dest" ] || [ -e "$units/$unit.socket" ] || [ -e "$units/$unit.service" ]; then
  [ -f "$dest/owner" ] && grep -qxF "$uid" "$dest/owner" ||
    { echo "Existing homepage files do not belong to this installation." >&2; exit 1; }
fi
if ! systemctl is-active --quiet "$unit.socket"; then
  busy="$(ss -H -ltn 'sport = :80')"
  [ -z "$busy" ] || { echo "Port 80 is already in use." >&2; exit 1; }
fi
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
printf '%s\n' "$uid" > "$stage/owner"
printf '%s\n%s\n' "$HS_BRAND_NAME" "$HS_BRAND_SLOGAN" > "$stage/brand"
sed "s/@UID@/$uid/g" "$root/host/system/$unit.service" > "$stage/$unit.service"
sudo install -d -m 755 "$dest"
sudo install -m 644 "$stage/owner" "$stage/brand" "$root/services/homepage/"{server.py,index.html,style.css,refresh.js,*.png} "$dest/"
sudo install -m 644 "$root/host/system/$unit.socket" "$stage/$unit.service" "$units/"
sudo systemctl daemon-reload
sudo systemctl enable --now "$unit.socket"
sudo systemctl try-restart "$unit.service"
curl -q --noproxy '*' -fsS --max-time 10 http://127.0.0.1/ | grep -F 'data-homepage' >/dev/null
echo "Homepage ready: http://$(hostname -I | awk '{print $1}')/"
