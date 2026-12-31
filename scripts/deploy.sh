#!/usr/bin/env bash
# Push quadlet/ and the auto-update timer drop-in to the server. Dry run by default.
#   export HOMESERVER=<user>@<server-ip>
#   scripts/deploy.sh            show what would change
#   scripts/deploy.sh --apply --confirm-host user@address    record, copy, pre-pull images, reload, restart and verify
#   scripts/deploy.sh --rollback ID                          preview a guarded rollback
#   scripts/deploy.sh --rollback ID --apply --confirm-host user@address
# Uses your SSH key (ssh-copy-id first). Never puts a password on a command line.
# If the secret files (database and admin passwords) are missing on the server, --apply creates them first: you are asked for
# each one, or press Enter to have a strong password generated and shown once (scripts/setup-secrets.sh).
# Machine-specific settings go in ~/.config/containers/systemd/<unit>.container.d/*.conf on the
# server (see host/quadlet-overrides.example). Those folders are never touched or deleted here.
set -euo pipefail
. "$(dirname "$0")/../lib/brand.sh"
hs_brand_load || exit 1
. "$(dirname "$0")/../lib/config.sh" && hs_config_load host services || exit 1   # the settings: scripts/config.sh show
. "$(dirname "$0")/../lib/render.sh"
. "$(dirname "$0")/../lib/remote.sh"
. "$(dirname "$0")/../lib/event-log.sh"
HOST="$HOMESERVER"
[ -n "$HOST" ] || { echo "$0: set HOMESERVER=<user>@<server-ip>, for example: export HOMESERVER=me@192.168.1.50 (or HOMESERVER=... in ~/.config/homeserver/host.conf)" >&2; exit 1; }
apply=0
rollback_id=""
if [ "${1:-}" = --rollback ]; then
  [ "$#" -ge 2 ] || { echo "Usage: $0 --rollback ID [--apply --confirm-host user@address]" >&2; exit 2; }
  rollback_id="$2"; shift 2
  case "$rollback_id" in ''|*[!A-Za-z0-9._-]*|.*) echo "Invalid deployment ID." >&2; exit 2 ;; esac
  if [ "$#" -gt 0 ]; then
    [ "$1" = --apply ] || { echo "Usage: $0 --rollback ID [--apply --confirm-host user@address]" >&2; exit 2; }
    shift; hs_confirm_host "$HOST" "$@" || exit 2; apply=1
  fi
  action=preview; [ "$apply" = 0 ] || action=rollback
  ssh "$HOST" "bash -s -- $action '$rollback_id' '$HS_BRAND_COMMAND'" < "$(dirname "$0")/deploy-transaction.sh"
  [ "$apply" = 0 ] || echo "Rollback finished for deployment $rollback_id."
  exit 0
elif [ "$#" -gt 0 ]; then
  [ "$1" = --apply ] || { echo "Usage: $0 [--apply --confirm-host user@address]" >&2; exit 2; }
  shift; hs_confirm_host "$HOST" "$@" || exit 2; apply=1
fi
cd "$(dirname "$0")/.."
DEST_Q='.config/containers/systemd'
DEST_T='.config/systemd/user/podman-auto-update.timer.d'
RSYNC_Q=(--checksum --delete --exclude='*.d/' --exclude='*.d')

# The units to deploy: Quadlet files plus the optional ones you switched on in optional/enabled (a local file, not committed:
# one name per line, each with an optional/<name>.container). Nothing optional is ever deployed unless you list it.
stage=$(mktemp -d); rdir=""; transaction_id=""; current_step="preflight"
deploy_exit() {
  local rc="$1" done_steps=""
  trap - EXIT
  if [ "$rc" != 0 ] && [ -n "$transaction_id" ]; then
    ssh "$HOST" "bash -s -- fail '$transaction_id' '$HS_BRAND_COMMAND' '$current_step' '$rc'" < scripts/deploy-transaction.sh >/dev/null 2>&1 || true
    done_steps="$(ssh "$HOST" "cat ~/.local/state/$HS_BRAND_COMMAND/deployments/$transaction_id/completed.log" 2>/dev/null || true)"
    echo "Deployment $transaction_id failed during: $current_step." >&2
    echo "Completed steps: $(printf '%s' "$done_steps" | tr '\n' ' ' | sed 's/ *$//')." >&2
    echo "Inspect with: scripts/deploy.sh --rollback $transaction_id" >&2
    echo "If the preview is safe, roll back with: scripts/deploy.sh --rollback $transaction_id --apply --confirm-host $HOST" >&2
  fi
  [ -z "$rdir" ] || ssh "$HOST" "rm -rf -- '$rdir'" >/dev/null 2>&1 || true
  rm -rf "$stage"
  hs_event_exit "$rc"
  exit "$rc"
}
trap 'deploy_exit "$?"' EXIT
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

mark_step() {
  ssh "$HOST" "bash -s -- mark '$transaction_id' '$HS_BRAND_COMMAND' '$1'" < scripts/deploy-transaction.sh
}

# Prepare both the before and intended snapshots before creating secrets or changing units.
transaction_id="$(date -u +%Y%m%dT%H%M%SZ)-$$"
current_step="recording previous and intended state"
rdir=$(ssh "$HOST" 'mktemp -d')
ssh "$HOST" "mkdir -p '$rdir/stage' '$rdir/timer'"
rsync -a --delete "$stage/" "$HOST:$rdir/stage/"
rsync -a --delete systemd-user/podman-auto-update.timer.d/ "$HOST:$rdir/timer/"
ssh "$HOST" "bash -s -- prepare '$transaction_id' '$HS_BRAND_COMMAND' '$HOST' '$rdir/stage' '$rdir/timer'" < scripts/deploy-transaction.sh
mark_step prepared

current_step="preparing secrets"
if [ -n "$missing" ]; then
  echo "These secret files do not exist on the server yet:"; echo "$missing" | sed 's/^/  ~\//'
  # Create them ON the server (the passwords are typed or generated there and never travel in a command line).
  # With a person at the keyboard you are asked for each one, or press Enter to have a strong password generated and shown once.
  # Without one (an agent, CI) they are generated and NOT printed; the script says where to read them.
  scp -q scripts/setup-secrets.sh env/*.example "$HOST:$rdir/"
  if [ -t 0 ] && [ -t 1 ]; then
    ssh -t "$HOST" "bash $rdir/setup-secrets.sh --templates $rdir"
  else
    ssh "$HOST" "bash $rdir/setup-secrets.sh --generate --templates $rdir"
  fi
  missing=$(ssh "$HOST" 'cd ~; for f in '"$(echo $need)"'; do [ -s "$f" ] || echo "$f"; done')
  [ -z "$missing" ] || { echo "Still missing after setup:"; echo "$missing"; exit 1; }
fi
mark_step secrets-ready

current_step="reading deployment plan"
unit_plan=$(ssh "$HOST" "bash -s -- units '$transaction_id' '$HS_BRAND_COMMAND'" < scripts/deploy-transaction.sh)
changed=$(ssh "$HOST" "bash -s -- files '$transaction_id' '$HS_BRAND_COMMAND'" < scripts/deploy-transaction.sh | sed 's#^quadlet/##')
units=""; removed_units=""
while IFS=$'\t' read -r unit old_state new_present images; do
  [ -n "$unit" ] || continue
  if [ "$new_present" = 0 ]; then removed_units="$removed_units $unit.service"
  else units="$units $unit.service"; fi
done <<< "$unit_plan"
if [ -n "$removed_units" ]; then
  current_step="stopping removed services"
  for unit in $removed_units; do ssh "$HOST" "if systemctl --user is-active --quiet '$unit'; then systemctl --user stop '$unit'; fi"; done
  mark_step removed-services-stopped
fi
current_step="copying intended unit files"
rsync -ai "${RSYNC_Q[@]}" "$stage/" "$HOST:$DEST_Q/" >/dev/null
ssh "$HOST" "mkdir -p $DEST_T"
rsync -a --checksum systemd-user/podman-auto-update.timer.d/ "$HOST:$DEST_T/"
mark_step files-copied
current_step="reloading systemd"
ssh "$HOST" 'systemctl --user daemon-reload'
mark_step daemon-reloaded

# Create the host folders a changed unit mounts. A missing one makes Podman refuse to start the container
# ("statfs ...: no such file or directory"), which is how the browser desktop first failed to start.
current_step="creating required service folders"
for f in $changed; do
  [[ $f == *.container ]] || continue
  for d in $(sed -n 's/^Volume=%h\/\([^:]*\).*/\1/p' "$stage/$f"); do ssh "$HOST" "mkdir -p \"\$HOME/$d\""; done
done
mark_step folders-ready

# Pull the images first, so a registry outage cannot stop a service from coming back.
current_step="pre-pulling changed service images"
for f in $changed; do
  [[ $f == *.container ]] || continue
  img=$(grep -h '^Image=' "$stage/$f" | head -1 | sed 's/^Image=//')
  echo "pre-pull: $img"; ssh "$HOST" "podman image exists '$img' || podman pull -q '$img' >/dev/null"
done
mark_step images-pulled

# One command: systemd stops and starts each unit and its dependencies once, in order.
if [ -n "$units" ]; then
  current_step="restarting changed services"
  echo "restart:$units"
  start=$(date +%s); ssh "$HOST" "systemctl --user restart$units"; echo "restart took $(( $(date +%s) - start ))s"
  current_step="verifying changed services"
  echo "== container health =="; ssh "$HOST" "podman ps --format '{{.Names}}\t{{.Status}}'"
  for unit in $units; do
    ssh "$HOST" "systemctl --user is-active --quiet $unit" ||
      { echo "Could not verify $unit is active on $HOST." >&2; exit 1; }
  done
  mark_step services-verified
  echo "Verified active services:$units. Check application readiness separately."
else
  echo "No container units changed. Nothing to restart."
fi
current_step="recording successful deployment"
ssh "$HOST" "bash -s -- complete '$transaction_id' '$HS_BRAND_COMMAND'" < scripts/deploy-transaction.sh
echo "Recovery record: $transaction_id (inspect or roll back with scripts/deploy.sh --rollback $transaction_id)."
