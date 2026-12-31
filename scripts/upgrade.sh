#!/usr/bin/env bash
# Apply available package and compatible app image updates from this release.
#   scripts/upgrade.sh                 compare image pins and ask before applying
#   scripts/upgrade.sh --dry-run        show the plan; change nothing
#   scripts/upgrade.sh --yes            apply without a prompt
set -euo pipefail
. "$(dirname "$0")/../lib/event-log.sh"
repo="$(cd "$(dirname "$0")/.." && pwd)"
dry=0; yes=0; brief=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --dry-run) dry=1 ;;
    --yes) yes=1 ;;
    --brief) brief=1 ;;
    -h|--help)
      awk 'NR>1 && /^#/ {sub(/^# ?/ , ""); print; next} NR>1 {exit}' "$0"; exit 0 ;;
    *) echo "upgrade: unknown option $1 (try --help)" >&2; exit 2 ;;
  esac
  shift
done

unit_dir="$HOME/.config/containers/systemd"
case "$repo" in */) repo="${repo%/}" ;; esac
printf 'Checking running app images against %s\n' "$(cat "$repo/.release-version" 2>/dev/null || echo this checkout)"
[ -d "$unit_dir" ] || { echo "No installed container units found at $unit_dir."; exit 0; }
command -v podman >/dev/null 2>&1 || { echo "upgrade: Podman is not installed." >&2; exit 1; }
command -v systemctl >/dev/null 2>&1 || { echo "upgrade: systemctl is not installed." >&2; exit 1; }

package_plan=""
if command -v apt-get >/dev/null 2>&1; then
  command -v sudo >/dev/null 2>&1 || { echo 'upgrade: sudo is required to inspect and install package updates.' >&2; exit 1; }
  package_plan="$(sudo apt-get -s upgrade)" || { echo 'upgrade: could not simulate package updates.' >&2; exit 1; }
  package_count="$(printf '%s\n' "$package_plan" | awk '/^Inst /{n++} END{print n+0}')"
  if [ "$package_count" -gt 0 ]; then
    package_updates=1
    echo "APT package updates available: $package_count"
    if [ "$brief" = 0 ]; then
      printf '%s\n' "$package_plan" | awk '/^The following packages will be upgraded:/{show=1; print; next} show && /^ /{print; next} show{show=0} /^Inst /{print}'
    fi
  else
    package_updates=0
    echo 'No APT package updates are available.'
  fi
else
  package_updates=0
fi

is_image_forward_update() {
  local old="$1" new="$2" old_tag new_tag old_repo new_repo
  old="${old%@*}"; new="${new%@*}"
  old_repo="${old%:*}"; new_repo="${new%:*}"
  [ "$old_repo" = "$new_repo" ] || return 1
  old_tag="${old##*:}"; new_tag="${new##*:}"
  [[ "$old_tag" =~ ^v?([0-9]+)\.([0-9]+)\.([0-9]+)$ ]] || return 1
  local old_major="${BASH_REMATCH[1]}" old_minor="${BASH_REMATCH[2]}" old_patch="${BASH_REMATCH[3]}"
  [[ "$new_tag" =~ ^v?([0-9]+)\.([0-9]+)\.([0-9]+)$ ]] || return 1
  local new_major="${BASH_REMATCH[1]}" new_minor="${BASH_REMATCH[2]}" new_patch="${BASH_REMATCH[3]}"
  [ "$old_major" = "$new_major" ] && [ "$old_minor" = "$new_minor" ] && [ "$new_patch" -gt "$old_patch" ]
}

image_from() { sed -n 's/^Image=//p' "$1" | head -1; }
container_from() { sed -n 's/^ContainerName=//p' "$1" | head -1; }
unit_id() { basename "$1" .container; }

updates=(); old_images=(); new_images=(); containers=();
manual=(); stopped=(); immich_v4_notice=0; immich_v4_release_mismatch=0; immich_v4_server=""; immich_v4_ml="";
for installed in "$unit_dir"/*.container; do
  [ -f "$installed" ] || continue
  name="$(unit_id "$installed")"; released="$repo/quadlet/$name.container"
  [ -f "$released" ] || continue
  old_image="$(image_from "$installed")"; new_image="$(image_from "$released")"
  [ -n "$old_image" ] && [ -n "$new_image" ] || continue
  [ "$old_image" = "$new_image" ] && continue
  if [ "$name" = immich-server ] && [[ "$old_image" =~ immich-server:v?3\.[0-9]+\.[0-9]+$ ]] && [[ "$new_image" =~ immich-server:v?4\.[0-9]+\.[0-9]+$ ]]; then
    immich_v4_notice=1
    # v4 adds its own cache mount. Apart from that documented change, require
    # the installed server unit to match the released unit exactly.
    if diff -q <(sed -e '/^Image=/d' -e '\|/appdata/immich/cache:/cache:Z|d' "$installed") <(sed -e '/^Image=/d' -e '\|/appdata/immich/cache:/cache:Z|d' "$released") >/dev/null 2>&1; then
      immich_v4_server="$installed"
    else
      manual+=("$name: unit settings differ from the v4 release; review the unit before migrating")
      continue
    fi
    if ! systemctl --user is-active --quiet "$name.service"; then stopped+=("$name: installed but not running; left unchanged"); continue; fi
    container="$(container_from "$installed")"; container="${container:-$name}"
    running_image="$(podman inspect --format '{{.Config.Image}}' "$container" 2>/dev/null || true)"
    if [ "$running_image" != "$old_image" ]; then manual+=("$name: running image does not match its installed unit; review drift first"); immich_v4_server=""; continue; fi
    updates+=("$name"); old_images+=("$old_image"); new_images+=("$new_image"); containers+=("$container")
    continue
  fi
  if [ "$name" = immich-server ] && [[ "$old_image" =~ immich-server:v?4\.[0-9]+\.[0-9]+$ ]] && [[ "$new_image" =~ immich-server:v?3\.[0-9]+\.[0-9]+$ ]]; then
    immich_v4_release_mismatch=1
  fi
  if [ "$name" = immich-machine-learning ] && [[ "$old_image" =~ immich-machine-learning:v?3\.[0-9]+\.[0-9]+$ ]] && [[ "$new_image" =~ immich-machine-learning:v?4\.[0-9]+\.[0-9]+$ ]]; then
    if diff -q <(sed '/^Image=/d' "$installed") <(sed '/^Image=/d' "$released") >/dev/null 2>&1 && systemctl --user is-active --quiet "$name.service"; then
      container="$(container_from "$installed")"; container="${container:-$name}"
      running_image="$(podman inspect --format '{{.Config.Image}}' "$container" 2>/dev/null || true)"
      if [ "$running_image" = "$old_image" ]; then
        updates+=("$name"); old_images+=("$old_image"); new_images+=("$new_image"); containers+=("$container")
        immich_v4_ml="$installed"
        continue
      fi
    fi
    manual+=("$name: running image or unit differs from the v4 release; review drift first")
    continue
  fi
  if ! diff -q <(sed '/^Image=/d' "$installed") <(sed '/^Image=/d' "$released") >/dev/null 2>&1; then
    manual+=("$name: unit settings differ from this release; review the unit before updating")
    continue
  fi
  if ! is_image_forward_update "$old_image" "$new_image"; then
    manual+=("$name: $old_image -> $new_image (version or image change needs manual review)")
    continue
  fi
  if ! systemctl --user is-active --quiet "$name.service"; then
    stopped+=("$name: installed but not running; left unchanged")
    continue
  fi
  container="$(container_from "$installed")"; container="${container:-$name}"
  running_image="$(podman inspect --format '{{.Config.Image}}' "$container" 2>/dev/null || true)"
  if [ "$running_image" != "$old_image" ]; then
    manual+=("$name: running image does not match its installed unit; review drift first")
    continue
  fi
  updates+=("$name"); old_images+=("$old_image"); new_images+=("$new_image"); containers+=("$container")
done

# A released v4 server and an installed ML unit must move together. If the ML
# unit is stopped, drifted or absent from this release transition, do not start
# a server migration that could leave a mixed Immich version running.
if [ -n "$immich_v4_server" ] && [ -f "$unit_dir/immich-machine-learning.container" ]; then
  immich_ml_selected=0
  for name in "${updates[@]}"; do [ "$name" = immich-machine-learning ] && immich_ml_selected=1; done
  if [ "$immich_ml_selected" = 0 ]; then
    filtered_updates=(); filtered_old=(); filtered_new=(); filtered_containers=()
    for i in "${!updates[@]}"; do
      [ "${updates[$i]}" = immich-server ] && continue
      filtered_updates+=("${updates[$i]}"); filtered_old+=("${old_images[$i]}"); filtered_new+=("${new_images[$i]}"); filtered_containers+=("${containers[$i]}")
    done
    updates=("${filtered_updates[@]}"); old_images=("${filtered_old[@]}"); new_images=("${filtered_new[@]}"); containers=("${filtered_containers[@]}")
    immich_v4_server=""
    manual+=("immich-server: the installed machine-learning unit cannot be upgraded to the matching v4 release; no Immich services will be migrated")
  fi
fi

if [ "${#updates[@]}" -gt 0 ]; then
  echo; echo "App image updates available:"
  for i in "${!updates[@]}"; do printf '  %-24s %s -> %s\n' "${updates[$i]}" "${old_images[$i]}" "${new_images[$i]}"; done
else
  echo "No running app image updates are available."
fi

package_apply=1
if [ "$package_updates" = 1 ] && { [ -n "${SSH_CONNECTION:-}" ] || [ -n "${SSH_CLIENT:-}" ]; }; then
  package_apply=0
  echo 'Host package upgrades are deferred over SSH; run dominara upgrade at the local console to apply them.'
fi
if [ "${#stopped[@]}" -gt 0 ]; then echo; echo "Left unchanged:"; for item in "${stopped[@]}"; do echo "  $item"; done; fi
if [ "${#manual[@]}" -gt 0 ]; then echo; echo "Needs manual review (not applied):"; for item in "${manual[@]}"; do echo "  $item"; done; fi
if [ "$immich_v4_release_mismatch" = 1 ]; then
  cat <<'EOF'
Immich v4 is installed, but this Dominara release still pins Immich v3.
  `dominara upgrade` will leave Immich unchanged; it will not downgrade a major version.
  Use a Dominara release that pins Immich v4 before resuming Dominara-managed app updates.
EOF
fi
if [ "$immich_v4_notice" = 1 ]; then
  cat <<'EOF'
Immich v3 to v4 migration:
  Update every phone app to v3 or v4 first; v2 clients are not supported by Immich v4.
  `dominara upgrade` will make and verify a private PostgreSQL dump, pull the release-pinned v4 images, apply the released units and run Immich's database migration.
  Your photo originals are mounted unchanged. Keep your normal photo backup current; the database dump is the recovery point for the schema migration.
  Review docs/IMMICH_V4_MIGRATION.md. PostgreSQL 19 remains a separate migration.
EOF
fi
[ "${#updates[@]}" = 0 ] || echo "Read app release notes and make sure data has a restorable backup. Database migrations may need an app-specific plan."

[ "${#updates[@]}" -gt 0 ] || { [ "$package_updates" = 1 ] && [ "$package_apply" = 1 ]; } || exit 0
if [ "$dry" = 1 ]; then
  echo; echo "Dry run: no packages, app units, images or services were changed."
  if [ "${#updates[@]}" -gt 0 ] || { [ "$package_updates" = 1 ] && [ "$package_apply" = 1 ]; }; then
    echo 'To apply available updates, run: dominara upgrade'
  fi
  exit 0
fi
if [ "$yes" = 0 ]; then
  if [ ! -t 0 ] || [ ! -t 1 ]; then echo "No app services were changed. Run at a terminal or pass --yes after reviewing the plan." >&2; exit 1; fi
  if [ "$immich_v4_notice" = 1 ]; then prompt='Have you updated every Immich phone app to v3 or v4, and do you want to start the backed up Immich v4 migration? [y/N] '
  elif [ "$package_apply" = 1 ] && [ "${#updates[@]}" -gt 0 ]; then prompt='Apply these package and app image updates? [y/N] '
  elif [ "$package_apply" = 1 ]; then prompt='Apply these package updates? [y/N] '
  else prompt='Apply these app image updates? [y/N] '; fi
  printf '\n%s' "$prompt"
  read -r answer || answer=n
  case "$answer" in y|Y|yes|YES) ;; *) echo "No app units, images or services were changed."; exit 0 ;; esac
fi

hs_event_start upgrade server || true
trap 'hs_event_exit $?' EXIT

if [ "$package_updates" = 1 ] && [ "$package_apply" = 1 ]; then
  echo 'Applying the simulated APT upgrade plan.'
  sudo apt-get -y upgrade || { echo 'upgrade: package installation failed; app containers were left unchanged.' >&2; exit 1; }
fi

# Refuse symlinked config parents so an update cannot write into another tree.
for p in "$HOME/.config" "$HOME/.config/containers" "$unit_dir"; do
  [ ! -L "$p" ] || { echo "upgrade: refusing symlinked unit path $p." >&2; exit 1; }
done

# Immich v4 changes the database schema. Capture and verify a private database
# dump before any v4 unit is installed or service is stopped. Photo originals
# are never written by this migration.
if [ "$immich_v4_notice" = 1 ] && [ -n "$immich_v4_server" ]; then
  dump_dir="$HOME/homeserver/db-dumps"
  for p in "$HOME/homeserver" "$HOME/homeserver/appdata" "$HOME/homeserver/appdata/immich" "$dump_dir"; do
    [ ! -L "$p" ] || { echo "upgrade: refusing symlinked Immich backup path $p." >&2; exit 1; }
  done
  [ -d "$HOME/homeserver/appdata/immich" ] || { echo 'upgrade: Immich database data directory is missing.' >&2; exit 1; }
  mkdir -p "$dump_dir"; chmod 700 "$dump_dir"
  dump="$dump_dir/immich-pre-v4-$(date -u +%Y%m%d-%H%M%S).sql.gz"
  [ ! -e "$dump" ] || { echo "upgrade: backup already exists: $dump" >&2; exit 1; }
  tmp_dump="$dump.tmp.$$"
  umask 077
  echo 'Creating and verifying Immich database recovery dump before migration.'
  if ! podman exec immich-database sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB"' | gzip -1 > "$tmp_dump"; then
    rm -f "$tmp_dump"; echo 'upgrade: Immich database dump failed; no Immich files or services were changed.' >&2; exit 1
  fi
  chmod 600 "$tmp_dump"
  if ! gzip -t "$tmp_dump" || ! gzip -cd "$tmp_dump" | tail -n 5 | grep -q 'Dump completed'; then
    rm -f "$tmp_dump"; echo 'upgrade: Immich database dump did not pass integrity checks; migration cancelled.' >&2; exit 1
  fi
  mv "$tmp_dump" "$dump"
  echo "Verified Immich database dump: $dump"
fi
backup="$HOME/.config/containers/systemd.bak-upgrade-$(date -u +%Y%m%d-%H%M%S)"
[ ! -e "$backup" ] || { echo "upgrade: backup path already exists: $backup" >&2; exit 1; }
mkdir -m 700 "$backup"
for name in "${updates[@]}"; do cp -p "$unit_dir/$name.container" "$backup/"; done
echo "Saved previous unit files in $backup"

# Pull every candidate before changing a unit file. A failed pull leaves the
# running services and installed units as they were.
for i in "${!updates[@]}"; do
  echo "Pulling ${new_images[$i]}"
  podman pull "${new_images[$i]}" || { echo "upgrade: image pull failed; no unit files were changed." >&2; exit 1; }
done
for i in "${!updates[@]}"; do
  f="$unit_dir/${updates[$i]}.container"; tmp="$(mktemp "$unit_dir/.upgrade.XXXXXX")"
  if [ "${updates[$i]}" = immich-server ] && [ "$immich_v4_notice" = 1 ]; then
    cp "$repo/quadlet/immich-server.container" "$tmp"
    chmod --reference="$f" "$tmp" && mv -f "$tmp" "$f"
    continue
  fi
  if ! awk -v image="${new_images[$i]}" 'BEGIN {seen=0} /^Image=/ {if (!seen) print "Image=" image; seen=1; next} {print} END {if (!seen) exit 1}' "$f" > "$tmp"; then
    rm -f "$tmp"; echo "upgrade: could not update the image line in ${updates[$i]}.container." >&2; exit 1
  fi
  chmod --reference="$f" "$tmp" && mv -f "$tmp" "$f"
done
if ! systemctl --user daemon-reload; then echo "upgrade: systemd could not reload the updated unit files; backup is at $backup." >&2; exit 1; fi
services=(); for name in "${updates[@]}"; do services+=("$name.service"); done
if ! systemctl --user restart "${services[@]}"; then echo "upgrade: restart failed; backup is at $backup. Restore its unit files and review database recovery before rolling back an app." >&2; exit 1; fi

bad=0
for i in "${!updates[@]}"; do
  name="${updates[$i]}"; container="${containers[$i]}"; source="$repo/quadlet/$name.container"; state=""
  systemctl --user is-active --quiet "$name.service" || { echo "  $name: service is not active"; bad=1; continue; }
  if grep -q '^HealthCmd=' "$source"; then
    tries=0
    while [ "$tries" -lt 36 ]; do
      state="$(podman inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$container" 2>/dev/null || true)"
      [ "$state" = healthy ] && break
      [ "$state" = unhealthy ] && break
      tries=$((tries+1)); sleep 5
    done
    [ "$state" = healthy ] || { echo "  $name: health is $state (backup: $backup)"; bad=1; continue; }
  fi
  echo "  $name: active on ${new_images[$i]}${state:+, health $state}"
done
[ "$bad" = 0 ] || { echo "Some upgraded apps did not pass verification. Unit backups remain at $backup; do not roll back a database-backed app without its matching database recovery plan." >&2; exit 1; }
echo "App image updates complete. Check each app in its browser or client."
