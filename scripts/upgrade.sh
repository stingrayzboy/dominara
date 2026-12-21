#!/usr/bin/env bash
# Apply available package and compatible app image updates from this release.
#   scripts/upgrade.sh                 compare image pins and ask before applying
#   scripts/upgrade.sh --dry-run        show the plan; change nothing
#   scripts/upgrade.sh --yes            apply without a prompt
set -euo pipefail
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
manual=(); stopped=(); immich_v4_notice=0; immich_v4_release_mismatch=0;
for installed in "$unit_dir"/*.container; do
  [ -f "$installed" ] || continue
  name="$(unit_id "$installed")"; released="$repo/quadlet/$name.container"
  [ -f "$released" ] || continue
  old_image="$(image_from "$installed")"; new_image="$(image_from "$released")"
  [ -n "$old_image" ] && [ -n "$new_image" ] || continue
  [ "$old_image" = "$new_image" ] && continue
  if [ "$name" = immich-server ] && [[ "$old_image" =~ immich-server:v?3\.[0-9]+\.[0-9]+$ ]] && [[ "$new_image" =~ immich-server:v?4\.[0-9]+\.[0-9]+$ ]]; then
    immich_v4_notice=1
  fi
  if [ "$name" = immich-server ] && [[ "$old_image" =~ immich-server:v?4\.[0-9]+\.[0-9]+$ ]] && [[ "$new_image" =~ immich-server:v?3\.[0-9]+\.[0-9]+$ ]]; then
    immich_v4_release_mismatch=1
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
Immich v4 preparation:
  Update every Immich phone app to v3 or v4 before changing the server; v2 mobile apps are not supported by Immich v4.
  Confirm a recent, restorable backup of the Immich database and photo originals. Immich v4 runs database migrations, and app downgrades are not supported without restoring the matching database backup.
  Review docs/IMMICH_V4_MIGRATION.md. PostgreSQL 19 is a separate migration; this release keeps the current PostgreSQL image for the Immich v4 app step.
  Dominara will not apply this major upgrade through `dominara upgrade`.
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
  if [ "$package_apply" = 1 ] && [ "${#updates[@]}" -gt 0 ]; then prompt='Apply these package and app image updates? [y/N] '
  elif [ "$package_apply" = 1 ]; then prompt='Apply these package updates? [y/N] '
  else prompt='Apply these app image updates? [y/N] '; fi
  printf '\n%s' "$prompt"
  read -r answer || answer=n
  case "$answer" in y|Y|yes|YES) ;; *) echo "No app units, images or services were changed."; exit 0 ;; esac
fi

if [ "$package_updates" = 1 ] && [ "$package_apply" = 1 ]; then
  echo 'Applying the simulated APT upgrade plan.'
  sudo apt-get -y upgrade || { echo 'upgrade: package installation failed; app containers were left unchanged.' >&2; exit 1; }
fi

# Refuse symlinked config parents so an update cannot write into another tree.
for p in "$HOME/.config" "$HOME/.config/containers" "$unit_dir"; do
  [ ! -L "$p" ] || { echo "upgrade: refusing symlinked unit path $p." >&2; exit 1; }
done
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
