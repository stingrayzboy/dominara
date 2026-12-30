#!/usr/bin/env bash
# Read-only identity checks for the USB backup formatter. The formatter must
# call hs_disk_identity_run immediately before each destructive sudo command.

hs_disk_identity_fail() {
  printf 'Refusing to format the backup disk: %s. No formatting command was run after this check; earlier steps, if any, may already have changed the disk. Inspect it before retrying.\n' "$1" >&2
  return 1
}

hs_disk_identity_trim() {
  printf '%s' "$1" | sed 's/^[[:space:]]*//;s/[[:space:]]*$//'
}

hs_disk_identity_field() {
  local field="$1" device="$2" value
  value="$(lsblk -dnro "$field" "$device" 2>/dev/null)" || return 1
  hs_disk_identity_trim "$value"
}

hs_disk_identity_find_by_id() {
  local device_real="$1" by_id_dir="${2:-/dev/disk/by-id}" candidate candidate_real pattern
  for pattern in wwn-* ata-* nvme-* scsi-* usb-*; do
    for candidate in "$by_id_dir"/$pattern; do
      [ -L "$candidate" ] || continue
      case "$candidate" in *-part[0-9]*) continue ;; esac
      candidate_real="$(readlink -f "$candidate" 2>/dev/null)" || continue
      [ "$candidate_real" = "$device_real" ] || continue
      printf '%s\n' "$candidate"
      return 0
    done
  done
  return 1
}

hs_disk_identity_capture() {
  local input="$1" by_id_dir="${2:-/dev/disk/by-id}" device_real device_type serial model size stable
  device_real="$(readlink -f "$input" 2>/dev/null)" || { hs_disk_identity_fail "cannot resolve $input"; return 1; }
  device_type="$(lsblk -dnro TYPE "$device_real" 2>/dev/null)" || { hs_disk_identity_fail "cannot read the device type"; return 1; }
  [ "$device_type" = disk ] || { hs_disk_identity_fail "the resolved device is not a whole disk"; return 1; }
  serial="$(hs_disk_identity_field SERIAL "$device_real")" || { hs_disk_identity_fail "cannot read the drive serial"; return 1; }
  model="$(hs_disk_identity_field MODEL "$device_real")" || { hs_disk_identity_fail "cannot read the drive model"; return 1; }
  size="$(lsblk -bdnro SIZE "$device_real" 2>/dev/null)" || { hs_disk_identity_fail "cannot read the drive capacity"; return 1; }
  size="$(hs_disk_identity_trim "$size")"
  [ -n "$serial" ] || { hs_disk_identity_fail "the drive has no readable serial number"; return 1; }
  [ -n "$model" ] || { hs_disk_identity_fail "the drive has no readable model"; return 1; }
  [[ "$size" =~ ^[0-9]+$ ]] && [ "$size" -gt 0 ] || { hs_disk_identity_fail "the drive capacity is missing or invalid"; return 1; }
  stable="$(hs_disk_identity_find_by_id "$device_real" "$by_id_dir")" || { hs_disk_identity_fail "no stable /dev/disk/by-id identity matches $device_real"; return 1; }

  HS_DISK_ID_PATH="$stable"
  HS_DISK_ID_REAL="$device_real"
  HS_DISK_ID_SERIAL="$serial"
  HS_DISK_ID_MODEL="$model"
  HS_DISK_ID_SIZE="$size"
}

hs_disk_identity_verify() {
  local device_real device_type serial model size mounts
  device_real="$(readlink -f "$HS_DISK_ID_PATH" 2>/dev/null)" || { hs_disk_identity_fail "the stable device path no longer resolves"; return 1; }
  [ "$device_real" = "$HS_DISK_ID_REAL" ] || { hs_disk_identity_fail "the stable path now resolves to a different device"; return 1; }
  device_type="$(lsblk -dnro TYPE "$HS_DISK_ID_PATH" 2>/dev/null)" || { hs_disk_identity_fail "cannot re-read the device type"; return 1; }
  [ "$device_type" = disk ] || { hs_disk_identity_fail "the selected device is no longer a whole disk"; return 1; }
  serial="$(hs_disk_identity_field SERIAL "$HS_DISK_ID_PATH")" || { hs_disk_identity_fail "cannot re-read the drive serial"; return 1; }
  model="$(hs_disk_identity_field MODEL "$HS_DISK_ID_PATH")" || { hs_disk_identity_fail "cannot re-read the drive model"; return 1; }
  size="$(lsblk -bdnro SIZE "$HS_DISK_ID_PATH" 2>/dev/null)" || { hs_disk_identity_fail "cannot re-read the drive capacity"; return 1; }
  size="$(hs_disk_identity_trim "$size")"
  [ "$serial" = "$HS_DISK_ID_SERIAL" ] || { hs_disk_identity_fail "the drive serial changed"; return 1; }
  [ "$model" = "$HS_DISK_ID_MODEL" ] || { hs_disk_identity_fail "the drive model changed"; return 1; }
  [ "$size" = "$HS_DISK_ID_SIZE" ] || { hs_disk_identity_fail "the drive capacity changed"; return 1; }
  mounts="$(lsblk -rno MOUNTPOINTS "$HS_DISK_ID_PATH" 2>/dev/null)" || { hs_disk_identity_fail "cannot check mounted partitions"; return 1; }
  mounts="$(printf '%s\n' "$mounts" | sed '/^[[:space:]]*$/d')"
  [ -z "$mounts" ] || { hs_disk_identity_fail "the drive or one of its partitions is mounted"; return 1; }
}

hs_disk_identity_run() {
  hs_disk_identity_verify || return 1
  "$@"
}
