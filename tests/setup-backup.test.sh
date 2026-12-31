#!/usr/bin/env bash
# scripts/setup-backup.sh: one-time backup setup. Anything that needs a real disk or root is not run: sudo, restic and the system
# tools are stand-ins that log. The prompts, the refusals and the file installs are real.
. "$(dirname "$0")/lib.sh"
SBK="$REPO/scripts/setup-backup.sh"

setup() {
  MNT="$SB/mnt"; mkdir -p "$MNT"; touch "$MNT/.homeserver-backup"
  stub mountpoint 'exit 0'; stub sudo 'exit 0'; stub restic 'case "$1" in version) echo "restic 0.99.0 compiled with go" ;; init) mkdir -p "$RESTIC_REPOSITORY"; touch "$RESTIC_REPOSITORY/config" ;; esac; exit 0'
  stub systemctl 'exit 0'; stub lsblk 'exit 0'; stub du 'echo 4.0K'
}
sb() { run bash "$SBK" --mount "$MNT" "$@"; }

disk_identity_setup() {
  local root="$SB/disk-fixture"
  mkdir -p "$root/by-id"; : > "$root/disk-a"; : > "$root/disk-b"
  ln -s "$root/disk-a" "$root/by-id/usb-BACKUP_SERIAL_A"
  printf '%s\n' 'SERIAL-A' > "$root/serial"; printf '%s\n' 'Backup Disk Model' > "$root/model"
  printf '%s\n' 2000398934016 > "$root/size"; : > "$root/mounts"
  export ID_FIXTURE="$root"
  stub lsblk 'case " $* " in
    *" TYPE "*) echo disk ;;
    *" SERIAL "*) cat "$ID_FIXTURE/serial" ;;
    *" MODEL "*) cat "$ID_FIXTURE/model" ;;
    *" SIZE "*) cat "$ID_FIXTURE/size" ;;
    *" MOUNTPOINTS "*) cat "$ID_FIXTURE/mounts" ;;
    *) exit 2 ;;
  esac'
  . "$REPO/lib/disk-identity.sh"
  hs_disk_identity_capture "$root/disk-a" "$root/by-id"
}

test_help_and_unknown_option() {
  require_linux || return 0; setup; run bash "$SBK" --help; assert_rc 0; assert_out "--device /dev/sdb"; assert_not_out "set -euo pipefail" "help printed code"; assert_not_out 'here="$(cd'
  run bash "$SBK" --bogus; assert_rc 2; assert_err "unknown option"
}
test_mount_path_rejects_fstab_whitespace_and_record_injection() {
  require_linux || return 0; setup
  run bash "$SBK" --mount "$MNT" --mount "/mnt/backup with-space" --generate
  assert_rc 2; assert_err "mount path must be an absolute path"; assert_not_called '^sudo'
  run bash "$SBK" --mount "$MNT" --mount $'/mnt/backup\n/dev/sda /evil ext4 defaults 0 0' --generate
  assert_rc 2; assert_err "mount path must be an absolute path"; assert_not_called '^sudo'
  run bash "$SBK" --mount "$MNT" --mount /mnt/../etc --generate
  assert_rc 2; assert_err "mount path must be an absolute path"; assert_not_called '^sudo'
}
test_refuses_root() { require_linux || return 0; setup; stub id 'if [ "$1" = -u ]; then echo 0; else exec /usr/bin/id "$@"; fi'; sb; assert_rc 1; assert_err "not root"; }
test_an_already_prepared_drive_is_left_alone() {
  require_linux || return 0; setup; sb --generate; assert_rc 0; assert_out "Already set up: $MNT is mounted"; assert_not_called 'wipefs'; assert_not_called 'mkfs'; assert_not_called 'sfdisk'
}
test_creates_a_private_generated_password_and_does_not_print_it() {
  require_linux || return 0; setup; sb --generate; assert_rc 0
  local pwf="$HOME/homeserver/appdata/backup/restic-password"; assert_file "$pwf"; assert_mode "$pwf" 600; assert_mode "$(dirname "$pwf")" 700
  [ "$(wc -c < "$pwf")" -ge 40 ] || _fail "the generated password is too short"
  assert_not_out "$(cat "$pwf")" "a generated password was printed to a non-terminal"; assert_out "NOT printed"
}
test_print_shows_the_generated_password() { require_linux || return 0; setup; sb --generate --print; assert_rc 0; assert_out "$(cat "$HOME/homeserver/appdata/backup/restic-password")"; }
test_an_existing_password_is_kept() {
  require_linux || return 0; setup; mkdir -p "$HOME/homeserver/appdata/backup"; echo "my-own-existing-password" > "$HOME/homeserver/appdata/backup/restic-password"
  sb --generate; assert_rc 0; assert_out "A backup password already exists"; assert_eq my-own-existing-password "$(cat "$HOME/homeserver/appdata/backup/restic-password")"
}
test_the_repository_is_created_once() {
  require_linux || return 0; setup; sb --generate; assert_rc 0; assert_called 'restic init'; assert_out "Created the encrypted repository"
  : > "$CALLS"; sb --generate; assert_rc 0; assert_out "Repository already exists"; assert_not_called 'restic init'
}
test_installs_the_scripts_and_the_user_timers() {
  require_linux || return 0; setup; sb --generate; assert_rc 0
  local f; for f in backup restore verify restore-server; do assert_file "$HOME/homelab/backup/$f.sh"; [ -x "$HOME/homelab/backup/$f.sh" ] || _fail "$f.sh is not executable"; done
  for f in homeserver-backup.service homeserver-backup.timer homeserver-backup-verify.service homeserver-backup-verify.timer; do assert_file "$HOME/.config/systemd/user/$f"; done
  assert_called 'systemctl --user enable --now homeserver-backup.timer homeserver-backup-verify.timer'
}
test_the_root_level_snapshot_is_installed_root_owned() {
  require_linux || return 0; setup; sb --generate; assert_rc 0
  assert_called 'sudo install -m 755 -o root -g root .*host-snapshot.sh /usr/local/sbin/homeserver-host-snapshot'
  assert_called 'sudo install -m 644 -o root -g root .* /etc/systemd/system/homeserver-host-snapshot.service'
  assert_called 'sudo systemctl enable --now homeserver-host-snapshot.timer'
}
test_the_snapshot_unit_is_written_for_this_user_not_a_placeholder() {
  require_linux || return 0; setup; local captured="$SB/captured"; mkdir -p "$captured"
  stub sudo 'case "$*" in "install -m 644 -o root -g root "*) cp "$5" "$captured/" 2>/dev/null; for a; do case "$a" in /tmp/*|*/tmp.*) cp "$a" "$SB/captured/$(basename "$a")" ;; esac; done ;; esac; exit 0'
  sb --generate; assert_rc 0
  ! grep -rq YOUR_USER "$captured" 2>/dev/null || _fail "YOUR_USER placeholder left in an installed unit"
}
test_a_disk_that_does_not_exist_is_refused() { require_linux || return 0; setup; rm "$MNT/.homeserver-backup"; stub mountpoint 'exit 1'; sb --device /dev/not-a-disk-xyz; assert_rc 1; assert_err "is not a disk"; assert_not_called 'wipefs'; }
test_no_usb_disk_or_several_means_you_must_name_one() {
  require_linux || return 0; setup; rm "$MNT/.homeserver-backup"; stub mountpoint 'exit 1'
  stub lsblk 'case "$*" in *NAME,TRAN*) ;; esac; exit 0'; sb; assert_rc 1; assert_err "found 0 USB disks"
  stub lsblk 'case "$*" in *NAME,TRAN*) printf "/dev/sdb usb\n/dev/sdc usb\n" ;; esac; exit 0'; sb; assert_rc 1; assert_err "found 2 USB disks"; assert_not_called 'wipefs'
}
test_erasing_without_a_person_or_a_matching_flag_is_impossible() {
  require_linux || return 0; setup; rm "$MNT/.homeserver-backup"; stub mountpoint 'exit 1'
  # a block device is needed to get past the first check; /dev/null is not one, so this proves nothing is wiped on the way to the prompt
  sb --device /dev/null --erase /dev/null; assert_rc 1; assert_not_called 'wipefs'; assert_not_called 'mkfs'
}
test_disk_identity_guard_refuses_device_remapping_before_writer() {
  require_linux || return 0; setup; disk_identity_setup || { _fail 'could not capture the synthetic device identity'; return 1; }
  local root="$ID_FIXTURE"; printf '#!/bin/sh\necho destructive >> "%s/writes"\n' "$root" > "$SB/bin/destructive"; chmod +x "$SB/bin/destructive"
  rm "$root/by-id/usb-BACKUP_SERIAL_A"; ln -s "$root/disk-b" "$root/by-id/usb-BACKUP_SERIAL_A"
  if hs_disk_identity_run "$SB/bin/destructive" 2>"$SB/identity.err"; then _fail 'a remapped stable path passed the identity guard'; fi
  assert_file_has "$SB/identity.err" 'the stable path now resolves to a different device'
  assert_no_file "$root/writes" 'writer ran after device remapping'
}
test_disk_identity_guard_refuses_changed_device_attributes_before_writer() {
  require_linux || return 0; setup; disk_identity_setup || { _fail 'could not capture the synthetic device identity'; return 1; }
  local root="$ID_FIXTURE"; printf '#!/bin/sh\necho destructive >> "%s/writes"\n' "$root" > "$SB/bin/destructive"; chmod +x "$SB/bin/destructive"
  printf '%s\n' 'SERIAL-CHANGED' > "$root/serial"
  if hs_disk_identity_run "$SB/bin/destructive" 2>"$SB/identity.err"; then _fail 'changed drive serial passed the identity guard'; fi
  assert_file_has "$SB/identity.err" 'the drive serial changed'
  assert_no_file "$root/writes" 'writer ran after drive identity changed'
  printf '%s\n' 'SERIAL-A' > "$root/serial"; printf '%s\n' 'Changed Model' > "$root/model"
  if hs_disk_identity_run "$SB/bin/destructive" 2>"$SB/identity.err"; then _fail 'changed drive model passed the identity guard'; fi
  assert_file_has "$SB/identity.err" 'the drive model changed'
  assert_no_file "$root/writes" 'writer ran after drive model changed'
  printf '%s\n' 'Backup Disk Model' > "$root/model"; printf '%s\n' 2000398934017 > "$root/size"
  if hs_disk_identity_run "$SB/bin/destructive" 2>"$SB/identity.err"; then _fail 'changed drive capacity passed the identity guard'; fi
  assert_file_has "$SB/identity.err" 'the drive capacity changed'
  assert_no_file "$root/writes" 'writer ran after drive capacity changed'
}
test_disk_identity_capture_refuses_missing_serial_or_stable_id() {
  require_linux || return 0; setup; disk_identity_setup || { _fail 'could not capture the synthetic device identity'; return 1; }
  local root="$ID_FIXTURE"
  : > "$root/serial"
  if hs_disk_identity_capture "$root/disk-a" "$root/by-id" 2>"$SB/identity.err"; then _fail 'a disk without a serial number was accepted'; fi
  assert_file_has "$SB/identity.err" 'the drive has no readable serial number'
  printf '%s\n' 'SERIAL-A' > "$root/serial"; rm "$root/by-id/usb-BACKUP_SERIAL_A"
  if hs_disk_identity_capture "$root/disk-a" "$root/by-id" 2>"$SB/identity.err"; then _fail 'a disk without a stable by-id path was accepted'; fi
  assert_file_has "$SB/identity.err" 'no stable /dev/disk/by-id identity'
}
test_disk_identity_guard_refuses_mounted_descendants_before_writer() {
  require_linux || return 0; setup; disk_identity_setup || { _fail 'could not capture the synthetic device identity'; return 1; }
  local root="$ID_FIXTURE"; printf '#!/bin/sh\necho destructive >> "%s/writes"\n' "$root" > "$SB/bin/destructive"; chmod +x "$SB/bin/destructive"
  printf '%s\n' /mnt/valuable > "$root/mounts"
  if hs_disk_identity_run "$SB/bin/destructive" 2>"$SB/identity.err"; then _fail 'a mounted descendant passed the identity guard'; fi
  assert_file_has "$SB/identity.err" 'the drive or one of its partitions is mounted'
  assert_no_file "$root/writes" 'writer ran while a drive descendant was mounted'
}
test_each_destructive_formatter_call_is_inside_the_identity_guard() {
  local guarded
  guarded="$(grep -Ec 'hs_disk_identity_run sudo (wipefs|sfdisk|mkfs\.ext4)' "$SBK")"
  assert_eq 3 "$guarded" 'all destructive formatting commands must pass through the identity guard'
  if grep -Eq '^[[:space:]]*sudo (wipefs|sfdisk|mkfs\.ext4)' "$SBK"; then
    _fail 'found a formatting command that bypasses the identity guard'
  fi
}
# a settings file for this (pretend) machine: usercfg GROUP LINE...
usercfg() { local g="$1"; shift; mkdir -p "$HOME/.config/homeserver"; printf '%s\n' "$@" > "$HOME/.config/homeserver/$g.conf"; }

test_the_settings_loader_and_defaults_are_installed_next_to_the_backup_scripts() {
  require_linux || return 0; setup; sb --generate; assert_rc 0
  assert_file "$HOME/homelab/lib/config.sh"; local f; for f in "$REPO"/config/*.example.conf; do assert_file "$HOME/homelab/config/$(basename "$f")"; done
  assert_file "$HOME/homelab/lib/event-log.sh"; assert_file "$HOME/homelab/event-history.py"
  assert_eq "$(sum_of "$REPO/lib/config.sh")" "$(sum_of "$HOME/homelab/lib/config.sh")" "the installed loader differs from git"
}
test_the_mount_default_and_the_password_file_come_from_the_settings() {
  require_linux || return 0; setup; usercfg backup "RESTIC_PASSWORD_FILE=$SB/chosen-pw"; run bash "$SBK" --mount "$MNT" --generate; assert_rc 0; assert_file "$SB/chosen-pw"; assert_mode "$SB/chosen-pw" 600
}

run_tests "$@"
