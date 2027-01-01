#!/usr/bin/env bash
# Real systemd/Quadlet and Restic checks on a disposable Ubuntu runner.
set -euo pipefail

repo="$(cd "$(dirname "$0")/../.." && pwd)"
user_home="$(getent passwd "$(id -un)" | cut -d: -f6)"
backup_mount="${BACKUP_MOUNT:-}"
fail() { echo "integration: $*" >&2; exit 1; }

[ "$(uname -s)" = Linux ] || fail "run only on a disposable Linux VM"
[ "$(id -u)" != 0 ] || fail "run as a dedicated rootless user"
[ -n "$user_home" ] && [ "$HOME" = "$user_home" ] || fail "HOME must belong to the disposable test user"
for command in podman restic systemctl findmnt git; do command -v "$command" >/dev/null || fail "missing $command"; done
[ -n "$backup_mount" ] && mountpoint -q "$backup_mount" || fail "BACKUP_MOUNT must be a mounted temporary filesystem"
[ "$(findmnt -n -o FSTYPE --target "$backup_mount")" = tmpfs ] || fail "BACKUP_MOUNT must be tmpfs"
[ -f "$backup_mount/.homeserver-backup" ] || fail "the temporary backup filesystem is not marked for this test"
systemctl --user show-environment >/dev/null || fail "the disposable user's systemd manager is not running"

unit_dir="$HOME/.config/containers/systemd"
generator_unit_dir="$backup_mount/quadlets"
for path in "$HOME/homeserver" "$HOME/homelab" "$HOME/backup-dumps" "$HOME/backup-host" "$HOME/.ssh" "$HOME/.config/containers/auth.json"; do
  [ ! -e "$path" ] || fail "refusing a non-empty test home ($path already exists)"
done
if [ -d "$unit_dir" ] && find "$unit_dir" -maxdepth 1 -type f \( -name '*.container' -o -name '*.network' -o -name '*.volume' \) -print -quit | grep -q .; then
  fail "refusing to replace existing Quadlet units in $unit_dir"
fi

mkdir -p "$HOME/.cache"
work="$(mktemp -d "$HOME/.cache/dominara-integration.XXXXXXXX")"
mkdir -p "$unit_dir"
mkdir -p "$generator_unit_dir"
systemctl --user set-environment QUADLET_UNIT_DIRS="$generator_unit_dir"
cleanup() {
  systemctl --user stop issue40-failed.service issue40.service >/dev/null 2>&1 || true
  podman rm -f dominara-issue40-smoke issue40-failed >/dev/null 2>&1 || true
  rm -f "$unit_dir/issue40.container" "$generator_unit_dir/issue40.container" "$generator_unit_dir/issue40-failed.container"
  systemctl --user unset-environment QUADLET_UNIT_DIRS >/dev/null 2>&1 || true
  systemctl --user daemon-reload >/dev/null 2>&1 || true
  rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

echo "Validating tracked Quadlet units with the installed generator"
generator=/usr/lib/systemd/system-generators/podman-system-generator
[ -x "$generator" ] || fail "Podman did not install its systemd generator"
QUADLET_UNIT_DIRS="$repo/quadlet" "$generator" -dryrun -user > "$work/quadlet.generated" 2>&1 ||
  { cat "$work/quadlet.generated" >&2; fail "the installed Quadlet generator rejected the repository units"; }
grep -q 'jellyfin.service' "$work/quadlet.generated" || fail "the generator did not render jellyfin.service"
grep -q 'immich-server.service' "$work/quadlet.generated" || fail "the generator did not render immich-server.service"
echo "Tracked Quadlets rendered successfully"

echo "Installing a minimal media module through the real module and bootstrap commands"
fixture="$work/project"
mkdir -p "$fixture"
git -C "$repo" archive --format=tar HEAD | tar -xf - -C "$fixture"
rm -rf "$fixture/modules" "$fixture/quadlet"
mkdir -p "$fixture/modules/media" "$fixture/quadlet"
cat > "$fixture/modules/media/module.conf" <<'CONF'
TITLE="Synthetic media service"
SUMMARY="Disposable service used by the Ubuntu integration lane."
KIND=container
ORDER=1
UNITS="issue40"
FOLDERS="appdata/media"
CONF
sed -i 's/^SERVICES_ENABLED=.*/SERVICES_ENABLED="issue40"   # list/' "$fixture/config/services.example.conf"
sed -i 's/^UPDATE_UNITS=.*/UPDATE_UNITS=issue40   # list/' "$fixture/config/services.example.conf"

write_unit() {
  local image="$1" revision="$2"
  cat > "$fixture/quadlet/issue40.container" <<UNIT
[Unit]
Description=Issue 40 disposable module lifecycle

[Container]
Image=$image
ContainerName=dominara-issue40-smoke
Exec=sleep 1d
Pull=missing
Label=integration.revision=$revision

[Install]
WantedBy=default.target
UNIT
}

write_unit docker.io/library/busybox:1.36.1 one
HS_MODULES_DIR="$fixture/modules" bash "$fixture/scripts/module.sh" install media -- --no-start --skip-storage-check
cp "$unit_dir/issue40.container" "$generator_unit_dir/issue40.container"
systemctl --user daemon-reload
if ! systemctl --user show issue40.service -p LoadState --value | grep -qx loaded; then
  echo "Installed user Quadlet files:" >&2
  find "$unit_dir" -maxdepth 1 -type f -print >&2
  echo "Quadlet generator input directory: $generator_unit_dir" >&2
  find "$generator_unit_dir" -maxdepth 1 -type f -print >&2
  echo "Installed Podman user generators:" >&2
  ls -la /usr/lib/systemd/user-generators >&2 || true
  echo "Generated user unit candidates:" >&2
  find "$XDG_RUNTIME_DIR/systemd" -maxdepth 4 -iname '*issue40*' -print >&2 2>/dev/null || true
  systemctl --user status issue40.service --no-pager >&2 || true
  journalctl --user -b --no-pager -n 40 >&2 || true
  [ ! -f "$unit_dir/issue40.container" ] || cat "$unit_dir/issue40.container" >&2
  QUADLET_UNIT_DIRS="$unit_dir" "$generator" -dryrun -user >&2 || true
  fail "module install did not produce a systemd service from its Quadlet"
fi
if ! systemctl --user start issue40.service; then
  systemctl --user status issue40.service --no-pager >&2 || true
  journalctl --user -b -u issue40.service --no-pager -n 80 >&2 || true
  fail "systemd could not start the installed module service"
fi
for _ in $(seq 1 60); do
  state="$(podman inspect --format '{{.State.Status}}' dominara-issue40-smoke 2>/dev/null || true)"
  [ "$state" = running ] && break
  sleep 1
done
[ "${state:-}" = running ] || fail "the first module version did not start"
case "$(podman inspect --format '{{.ImageName}}' dominara-issue40-smoke)" in *busybox:1.36.1) ;; *) fail "the first image version was not installed" ;; esac
echo "Module install passed: systemd started the first real rootless container"

echo "Updating the selected module and restarting its generated service"
write_unit docker.io/library/busybox:1.37.0 two
HS_MODULES_DIR="$fixture/modules" bash "$fixture/scripts/module.sh" install media -- --no-start --skip-storage-check
cp "$unit_dir/issue40.container" "$generator_unit_dir/issue40.container"
systemctl --user daemon-reload
systemctl --user restart issue40.service
for _ in $(seq 1 60); do
  state="$(podman inspect --format '{{.State.Status}}' dominara-issue40-smoke 2>/dev/null || true)"
  image="$(podman inspect --format '{{.ImageName}}' dominara-issue40-smoke 2>/dev/null || true)"
  [ "$state" = running ] && [[ "$image" == *busybox:1.37.0 ]] && break
  sleep 1
done
[ "${state:-}" = running ] && [[ "${image:-}" == *busybox:1.37.0 ]] ||
  fail "the updated Quadlet did not replace the running image"
[ "$(podman inspect --format '{{ index .Config.Labels "integration.revision" }}' dominara-issue40-smoke)" = two ] ||
  fail "the restarted container did not receive the updated unit"
echo "Module update passed: systemd replaced the running image from the updated Quadlet"

echo "Removing the module through the real lifecycle command"
HS_MODULES_DIR="$fixture/modules" bash "$fixture/scripts/module.sh" remove media --yes --units "$fixture/quadlet" --installed "$unit_dir"
rm -f "$generator_unit_dir/issue40.container"
systemctl --user daemon-reload
[ ! -e "$unit_dir/issue40.container" ] || fail "module removal left its Quadlet behind"
if podman container exists dominara-issue40-smoke; then fail "module removal left its container behind"; fi
echo "Module removal passed: generated service, container and module unit were removed"

echo "Checking a real systemd unit-start failure"
cat > "$generator_unit_dir/issue40-failed.container" <<'UNIT'
[Unit]
Description=Issue 40 expected start failure

[Container]
Image=docker.io/library/dominara-issue40-image-does-not-exist:missing
ContainerName=issue40-failed
Pull=never
Exec=sleep 1d

[Install]
WantedBy=default.target
UNIT
systemctl --user daemon-reload
if systemctl --user start issue40-failed.service > "$work/failed-start.out" 2>&1; then
  fail "systemd unexpectedly started a unit whose image is absent and Pull=never"
fi
grep -q 'failed' < <(systemctl --user show issue40-failed.service -p ActiveState --value) ||
  fail "systemd did not retain the expected failed unit state"
systemctl --user stop issue40-failed.service >/dev/null 2>&1 || true
rm -f "$generator_unit_dir/issue40-failed.container"
systemctl --user daemon-reload
echo "Failed unit start passed: systemd reported the missing image and retained failed state"

echo "Creating and verifying a synthetic Restic backup on tmpfs"
mkdir -p "$HOME/homeserver/data" "$HOME/homeserver/appdata/backup" "$HOME/homelab/monitoring/textfile" "$HOME/backup-host"
printf 'synthetic issue 40 payload\n' > "$HOME/homeserver/data/restore-check.txt"
printf '%s\n' "$(date +%s)" > "$HOME/backup-host/STAMP"
restic_password_file="$HOME/homeserver/appdata/backup/restic-password"
umask 077
openssl rand -hex 32 > "$restic_password_file"
chmod 600 "$restic_password_file"
export BACKUP_MOUNT="$backup_mount"
export BACKUP_DATA_ROOT="$HOME/homeserver"
export BACKUP_STATE="$HOME/homelab/backup"
export BACKUP_DUMPS="$HOME/backup-dumps"
export BACKUP_PROM_DIR="$HOME/homelab/monitoring/textfile"
export BACKUP_HOST_DIR="$HOME/backup-host"
export RESTIC_PASSWORD_FILE="$restic_password_file"
export BACKUP_GUARD_INTERVAL=1 BACKUP_PAUSE_AT=88 BACKUP_RESUME_AT=80 VERIFY_SAMPLE=5 VERIFY_SUBSET=100%
export RESTIC_REPOSITORY="$BACKUP_MOUNT/restic"
restic init >/dev/null

real_podman="$(command -v podman)"
stubbin="$work/stubbin"
mkdir -p "$stubbin"
cat > "$stubbin/podman" <<'STUB'
#!/usr/bin/env bash
if [ "${1:-}" = exec ]; then
  case "$*" in
    *pg_dumpall*) printf '%s\\n' '-- synthetic roles dump complete'; exit 0 ;;
    *pg_dump*) printf '%s\\n' '-- synthetic database dump complete'; exit 0 ;;
  esac
fi
exec __REAL_PODMAN__ "$@"
STUB
sed -i "s|__REAL_PODMAN__|$real_podman|" "$stubbin/podman"
chmod 755 "$stubbin/podman"
PATH="$stubbin:$PATH" bash "$repo/backup/backup.sh"
restic check --read-data >/dev/null
PATH="$stubbin:$PATH" bash "$repo/backup/verify.sh"
echo "Backup passed: production backup script wrote a real encrypted Restic snapshot and verify restored its synthetic data"

restore_target="$work/restored"
PATH="$stubbin:$PATH" bash "$repo/backup/restore.sh" get latest "$restore_target"
cmp "$HOME/homeserver/data/restore-check.txt" "$restore_target$HOME/homeserver/data/restore-check.txt"
echo "Restore passed: the production restore command recovered the synthetic file byte for byte"

failed_target="$work/failed-restore"
if PATH="$stubbin:$PATH" bash "$repo/backup/restore.sh" get issue40-no-such-snapshot "$failed_target" > "$work/failed-restore.out" 2>&1; then
  fail "restore unexpectedly accepted a missing snapshot"
fi
[ -d "$failed_target" ] || fail "failed restore did not leave its isolated target in place"
echo "Restore failure passed: an unavailable snapshot returned failure without touching live data"

echo "All disposable Ubuntu integration checks passed"
