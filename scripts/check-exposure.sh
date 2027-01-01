#!/usr/bin/env bash
# Read-only source policy check for published ports, host networking and host sockets.
#   scripts/check-exposure.sh [--root REPOSITORY]
# This checks tracked configuration. It does not inspect the running host, router or firewall.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
while [ "$#" -gt 0 ]; do
  case "$1" in
    --root) root="$2"; shift ;;
    -h|--help) awk 'NR>1 && /^#/ {sub(/^# ?/, ""); print; next} NR>1 {exit}' "$0"; exit 0 ;;
    *) echo "unknown option: $1 (try --help)" >&2; exit 2 ;;
  esac
  shift
done
inventory="$root/config/exposure.example.tsv"
network="$root/config/network.example.conf"
[ -r "$inventory" ] || { echo "exposure check: cannot read $inventory" >&2; exit 1; }
[ -r "$network" ] || { echo "exposure check: cannot read $network" >&2; exit 1; }

bad=0
fail() { echo "exposure check: $*" >&2; bad=1; }
count_inventory() {
  awk -F'|' -v kind="$1" -v file="$2" -v listener="$3" \
    '$1 == kind && $2 == file && $3 == listener { n++ } END { print n+0 }' "$inventory"
}

# Check each declared listener against its source and default audience.
while IFS='|' read -r kind file listener bind audience setting purpose || [ -n "${kind:-}" ]; do
  case "${kind:-}" in ''|\#*) continue ;; esac
  case "$kind" in
    publish)
      [ -r "$root/$file" ] || { fail "$file is missing (inventory: $listener)"; continue; }
      matches="$(awk -v want="PublishPort=$listener" '$0 == want { n++ } END { print n+0 }' "$root/$file")"
      [ "$matches" = 1 ] || fail "$file must contain exactly one PublishPort=$listener (found $matches)"
      case "$listener" in 127.0.0.1:*) expected_bind=127.0.0.1 ;; *) expected_bind=wildcard ;; esac
      [ "$bind" = "$expected_bind" ] || fail "$file listener $listener has bind [$bind], expected [$expected_bind]"
      if [ "$setting" != "-" ]; then
        defaults="$(sed -n "s/^$setting=\\([^[:space:]#]*\\).*/\\1/p" "$network")"
        [ "$defaults" = "$audience" ] || fail "$setting default is [$defaults], inventory expects [$audience] for $file"
      fi
      [ -n "$purpose" ] || fail "publish inventory row for $file has no purpose"
      ;;
    hostnet)
      [ -r "$root/$file" ] || { fail "$file is missing (host-network inventory)"; continue; }
      grep -qx 'Network=host' "$root/$file" || fail "$file is no longer a host-network unit"
      grep -Fq -- "$listener" "$root/$file" || fail "$file no longer has the inventoried listener $listener"
      [ "$audience" = localhost ] || fail "$file host-network listener must remain localhost-only"
      ;;
    socket)
      [ -r "$root/$file" ] || { fail "$file is missing (socket inventory)"; continue; }
      case "$listener" in
        *:*) address="${listener%:*}"; port="${listener##*:}" ;;
        *) address="*"; port="$listener" ;;
      esac
      if [ "$address" = "*" ]; then
        grep -Eq "^ListenStream=($port|0\\.0\\.0\\.0:$port|\\[::\\]:$port)$" "$root/$file" || fail "$file must listen on wildcard address port $port"
      else
        grep -qxF "ListenStream=$listener" "$root/$file" || fail "$file must listen on $listener"
      fi
      grep -qx 'IPAddressDeny=any' "$root/$file" || fail "$file must deny addresses by default"
      allow="$(sed -n 's/^IPAddressAllow=//p' "$root/$file")"
      expected="localhost 10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 100.64.0.0/10 fc00::/7"
      [ "$allow" = "$expected" ] || fail "$file must allow only localhost, private IPv4 and ULA/Tailscale IPv6 sources"
      [ "$audience" = lan+tailscale ] || fail "$file inventory audience must be lan+tailscale"
      [ "$bind" = 'wildcard plus systemd source filter' ] || fail "$file inventory must record its wildcard bind and source filter"
      ;;
    system)
      [ -r "$root/$file" ] || { fail "$file is missing (system-service inventory)"; continue; }
      grep -qx '   smb ports = 445 139' "$root/$file" || fail "$file must declare the inventoried SMB TCP ports"
      grep -qx '   disable netbios = yes' "$root/$file" || fail "$file must keep NetBIOS disabled"
      [ "$bind" = 'wildcard host service' ] || fail "$file inventory must record Samba's wildcard host bind"
      ;;
    *) fail "unknown inventory kind [$kind] for $file" ;;
  esac
done < "$inventory"

# Every actual published port must have exactly one inventory row. This catches a new or widened mapping.
for file in "$root"/quadlet/*.container "$root"/host/system/*.container; do
  [ -f "$file" ] || continue
  rel="${file#"$root"/}"
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in PublishPort=*) ;; *) continue ;; esac
    listener="${line#PublishPort=}"
    matches="$(count_inventory publish "$rel" "$listener")"
    [ "$matches" = 1 ] || fail "$rel has $line but the inventory has $matches matching rows"
  done < "$file"
done

# Every host-network unit must have an explicit, loopback-only inventory row.
for file in "$root"/quadlet/*.container "$root"/host/system/*.container; do
  [ -f "$file" ] || continue
  grep -qx 'Network=host' "$file" || continue
  rel="${file#"$root"/}"
  matches="$(awk -F'|' -v file="$rel" '$1 == "hostnet" && $2 == file { n++ } END { print n+0 }' "$inventory")"
  [ "$matches" = 1 ] || fail "$rel uses Network=host but has $matches host-network inventory rows"
done

if [ "$bad" = 1 ]; then exit 1; fi
echo "exposure check: tracked listeners match the inventory; published-port and host-network exceptions are explicit"
echo "exposure check: host firewall and router rules are not managed or verified by this source-only check"
