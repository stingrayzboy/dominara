#!/usr/bin/env bash
# shares  Show Samba share paths.
# connections  Show active share connections.
# users  List Samba accounts.
# check  Validate the configuration and check smbd.
# permissions  Show shared folder owners and modes.
# storage  Measure shared folders.
# disks  List devices with permanent IDs.
# smart /dev/disk/by-id/ID   Read SMART health for a whole disk from disks.  smart /dev/disk/by-id/ID
# password                   change your own Samba password interactively
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
. "$here/../lib/operations.sh"
op_begin nas system smbd.service "$@"
folders=("$HOME/homeserver/media/"{movies,tv,music,homevideos} "$HOME/homeserver/shared")
if [ "$1" != smart ] && [ "$#" != 1 ]; then op_usage "Unexpected arguments."; fi
case "$1" in
  check)
    testparm -s >/dev/null
    systemctl is-active smbd.service
    echo "Samba configuration valid and service active." ;;
  shares) testparm -s | awk '/^\[/{share=$0} /^[[:space:]]*path = / {print share, substr($0,index($0,"= ")+2)}' ;;
  connections) op_exec sudo smbstatus --shares ;;
  users) op_exec sudo pdbedit -L ;;
  permissions) op_exec stat -c '%A %U:%G %n' -- "${folders[@]}" ;;
  storage) op_exec du -sh -- "${folders[@]}" ;;
  disks)
    lsblk -o NAME,TYPE,SIZE,MODEL,FSTYPE,MOUNTPOINTS
    ls -l /dev/disk/by-id/ ;;
  smart)
    [ "$#" = 2 ] && [[ $2 =~ ^/dev/disk/by-id/[a-zA-Z0-9_.:+-]+$ ]] &&
      [ -b "$2" ] && [ "$(lsblk -dn -o TYPE "$2")" = disk ] ||
      op_usage "Choose a whole disk from /dev/disk/by-id/ (see disks)."
    op_exec sudo smartctl -H -A "$2" ;;
  password)
    [ -t 0 ] || op_error "A terminal is required."
    op_exec smbpasswd ;;
  *) op_usage "Unknown nas command: $1" ;;
esac
