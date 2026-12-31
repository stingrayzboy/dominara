#!/usr/bin/env bash
# Push quadlet/ and the auto-update timer drop-in to the server. Dry run by default.
#   export HOMESERVER=<user>@<server-ip>
#   scripts/deploy.sh            show what would change
#   scripts/deploy.sh --apply --confirm-host user@address    back up, copy, pre-pull images, reload, restart the changed units once
# Uses your SSH key (ssh-copy-id first). Never puts a password on a command line.
# If the secret files (database and admin passwords) are missing on the server, --apply creates them first: you are asked for
# each one, or press Enter to have a strong password generated and shown once (scripts/setup-secrets.sh).
# Machine-specific settings go in ~/.config/containers/systemd/<unit>.container.d/*.conf on the
# server (see host/quadlet-overrides.example). Those folders are never touched or deleted here.
set -euo pipefail
. "$(dirname "$0")/../lib/config.sh" && hs_config_load host services || exit 1   # the settings: scripts/config.sh show
. "$(dirname "$0")/../lib/render.sh"
. "$(dirname "$0")/../lib/remote.sh"
. "$(dirname "$0")/../lib/event-log.sh"
HOST="$HOMESERVER"
[ -n "$HOST" ] || { echo "$0: set HOMESERVER=<user>@<server-ip>, for example: export HOMESERVER=me@192.168.1.50 (or HOMESERVER=... in ~/.config/homeserver/host.conf)" >&2; exit 1; }
apply=0
if [ "$#" -gt 0 ]; then
  [ "$1" = --apply ] || { echo "Usage: $0 [--apply --confirm-host user@address]" >&2; exit 2; }
  shift
  hs_confirm_host "$HOST" "$@" || exit 2
  apply=1
fi
cd "$(dirname "$0")/.."
DEST_Q='.config/containers/systemd'
DEST_T='.config/systemd/user/podman-auto-update.timer.d'
RSYNC_Q=(--checksum --delete --exclude='*.d/' --exclude='*.d')

# The units to deploy: Quadlet files plus the optional ones you switched on in optional/enabled (a local file, not committed:
# one name per line, each with an optional/<name>.container). Nothing optional is ever deployed unless you list it.
stage=$(mktemp -d); trap 'rc=$?; rm -rf "$stage"; hs_event_exit "$rc"' EXIT
cp -a quadlet/. "$stage/"
rm -f "$stage/README.md" "$stage/AGENTS.md"
# Companions require local storage and first-login setup. Only bootstrap on
# the server can perform that review. Protect installed copies from --delete.
RSYNC_Q+=(--exclude=media-apps.network)
rm -f "$stage/media-apps.network"
for file in "$stage"/*.container; do
  name="${file##*/}"
  hs_media_companion "${name%.container}" || continue
  RSYNC_Q+=("--exclude=$name")
  rm -f "$file"
done
hs_optional_validate . || exit 1
for n in $(hs_optional_units .); do cp "optional/$n.container" "$stage/"; echo "(optional service switched on: $n)"; done

echo "== changes on $HOST (rsync dry run) =="
changes=$(rsync -ain "${RSYNC_Q[@]}" "$stage/" "$HOST:$DEST_Q/" | awk '!/^[.]|created directory|^cd\+\+\+/')
[ -n "$changes" ] && echo "$changes" || echo "(quadlet: no changes)"
timer_changes=$(rsync -ain --checksum systemd-user/podman-auto-update.timer.d/ "$HOST:$DEST_T/" | awk '!/^[.]/')
echo "${timer_changes:-(timer: no changes)}"

[ "$apply" = 1 ] || { echo; echo "Dry run only. Re-run with --apply --confirm-host $HOST."; exit 0; }
hs_event_start deploy server || true

# A Quadlet-only upgrade would strand the old scrape targets and data source.
if grep -q ' prometheus\.container$' <<< "$changes"; then
  ssh "$HOST" 'test -f ~/homelab/monitoring/exporters.py &&
    test -f ~/.config/systemd/user/monitoring-exporters.service &&
    grep -q "prometheus:9090" ~/homelab/monitoring/grafana-provisioning/datasources/datasources.yml &&
    grep -q "loki:3100" ~/homelab/monitoring/prometheus/prometheus.yml' ||
    { echo "Upgrade monitoring on the server first (see docs/MODULE_COMMANDS.md)." >&2; exit 1; }
fi

# Every env file the units reference must exist on the server before they restart.
need=$(grep -h '^EnvironmentFile=' "$stage"/*.container | sed 's/^EnvironmentFile=%h\///' | sort -u)
missing=$(ssh "$HOST" 'cd ~; for f in '"$(echo $need)"'; do [ -s "$f" ] || echo "$f"; done')
if [ -n "$missing" ]; then
  echo "These secret files do not exist on the server yet:"; echo "$missing" | sed 's/^/  ~\//'
  # Create them ON the server (the passwords are typed or generated there and never travel in a command line).
  # With a person at the keyboard you are asked for each one, or press Enter to have a strong password generated and shown once.
  # Without one (an agent, CI) they are generated and NOT printed; the script says where to read them.
  rdir=$(ssh "$HOST" 'mktemp -d')
  scp -q scripts/setup-secrets.sh env/*.example "$HOST:$rdir/"
  if [ -t 0 ] && [ -t 1 ]; then
    ssh -t "$HOST" "bash $rdir/setup-secrets.sh --templates $rdir"
  else
    ssh "$HOST" "bash $rdir/setup-secrets.sh --generate --templates $rdir"
  fi
  ssh "$HOST" "rm -rf $rdir"
  missing=$(ssh "$HOST" 'cd ~; for f in '"$(echo $need)"'; do [ -s "$f" ] || echo "$f"; done')
  [ -z "$missing" ] || { echo "Still missing after setup:"; echo "$missing"; exit 1; }
fi

# Keep a copy of what is there now. To roll back: rsync -a --delete --exclude="*.d" it back, then daemon-reload and restart the units (docs/RUNBOOK.md).
backup=".config/containers/systemd.bak-$(date +%Y%m%d-%H%M%S)"
ssh "$HOST" "cp -a $DEST_Q $backup && echo 'backup: ~/$backup'"
# Keep the newest 5 rollback copies; each deploy makes one and they would otherwise pile up.
ssh "$HOST" 'ls -dt ~/.config/containers/systemd.bak-* 2>/dev/null | tail -n +6 | xargs -r rm -rf'


changed=$(rsync -ai "${RSYNC_Q[@]}" "$stage/" "$HOST:$DEST_Q/" | awk '/^[<>c]f/ {print $2}')
ssh "$HOST" "mkdir -p $DEST_T"
rsync -a --checksum systemd-user/podman-auto-update.timer.d/ "$HOST:$DEST_T/"
ssh "$HOST" 'systemctl --user daemon-reload'

units=""
for f in $changed; do [[ $f == *.container ]] && units="$units ${f%.container}.service"; done
[ -n "$units" ] || { echo "No container units changed. Nothing to restart."; exit 0; }

# Create the host folders a changed unit mounts. A missing one makes Podman refuse to start the container
# ("statfs ...: no such file or directory"), which is how the browser desktop first failed to start.
for f in $changed; do
  [[ $f == *.container ]] || continue
  for d in $(sed -n 's/^Volume=%h\/\([^:]*\).*/\1/p' "$stage/$f"); do ssh "$HOST" "mkdir -p \"\$HOME/$d\""; done
done

# Pull the images first, so a registry outage cannot stop a service from coming back.
for f in $changed; do
  [[ $f == *.container ]] || continue
  img=$(grep -h '^Image=' "$stage/$f" | head -1 | sed 's/^Image=//')
  echo "pre-pull: $img"; ssh "$HOST" "podman image exists '$img' || podman pull -q '$img' >/dev/null"
done

# One command: systemd stops and starts each unit and its dependencies once, in order.
echo "restart:$units"
start=$(date +%s); ssh "$HOST" "systemctl --user restart$units"; echo "restart took $(( $(date +%s) - start ))s"
echo "== container health =="; ssh "$HOST" "podman ps --format '{{.Names}}\t{{.Status}}'"
for unit in $units; do
  # is-active with multiple names succeeds if ANY one is active.
  ssh "$HOST" "systemctl --user is-active --quiet $unit" ||
    { echo "Could not verify $unit is active on $HOST." >&2; exit 1; }
done
echo "Verified active services:$units. Check application readiness separately."
